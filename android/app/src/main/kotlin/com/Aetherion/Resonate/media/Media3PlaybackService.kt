package com.Aetherion.Resonate.media

import android.content.Context
import android.net.Uri
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.exoplayer.PlayerMessage
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.aetherion.resonate.dsp.DspEngineSinkHook
import com.aetherion.resonate.dsp.DjScratchTimestampLedger
import com.aetherion.resonate.dsp.DjScratchControlMailbox
import com.aetherion.resonate.dsp.DjScratchTrackPcmWindowSource
import com.aetherion.resonate.dsp.DjScratchSpeedMapping
import com.aetherion.resonate.dsp.DjScratchOutputRouteGeneration
import com.aetherion.resonate.dsp.DjScratchReleaseTailOwnership
import com.aetherion.resonate.dsp.DjScratchReleaseTailBuffer
import com.aetherion.resonate.dsp.DjScratchReleaseLifecycle
import com.aetherion.resonate.dsp.DjScratchReleaseTransferCoordinator
import com.aetherion.resonate.dsp.DjScratchPcmReleaseRenderer
import com.aetherion.resonate.dsp.DjScratchPcmReleaseRendererAdapter
import java.nio.ByteBuffer
import com.aetherion.resonate.dsp.DspEngineRegistry
import com.Aetherion.Resonate.R
import com.Aetherion.Resonate.BuildConfig
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

// Build variants opt into the PCM scratch path for controlled device validation.
// Production promotion remains separate from enabling a release-candidate build.
private val ENABLE_DJ_SCRATCH_AUDIO = BuildConfig.ENABLE_DJ_SCRATCH_TESTING

/**
 * Media3 playback service with active/standby decks. The provider owns the
 * production handoff while this service owns native transport, MediaSession,
 * DSP and equal-power crossfade execution.
 */
@OptIn(UnstableApi::class)
class Media3PlaybackService : MediaSessionService() {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var mediaSession: MediaSession? = null
    private lateinit var activePlayer: ExoPlayer
    private var standbyPlayer: ExoPlayer? = null
    // Short DJ samples are mixed by a service-owned player. It has no MediaSession
    // and never requests focus, so the canonical queue remains the sole transport owner.
    private var auxiliaryPlayer: ExoPlayer? = null
    private var auxiliaryBaseVolume = 0f
    // Voice feedback has its own mixer so DJ samples cannot cut off speech
    // and cue cleanup cannot stop an in-progress DJ one-shot.
    private var voiceCuePlayer: ExoPlayer? = null
    // Isolated music audition decks with independent native DSP processors.
    private var previewOutgoingPlayer: ExoPlayer? = null
    private var previewIncomingPlayer: ExoPlayer? = null
    private var previewOutgoingListener: Player.Listener? = null
    private var previewIncomingListener: Player.Listener? = null
    private var previewRampRunnable: Runnable? = null
    private var previewPrepareTimeout: Runnable? = null
    private var previewSfxPlayer: ExoPlayer? = null
    private var previewSfxListener: Player.Listener? = null
    private var previewSfxStartRunnable: Runnable? = null
    private var previewSfxRampRunnable: Runnable? = null
    private var previewSfxPending = false
    private var previewSfxActive = false
    private var previewMusicComplete = false
    private var previewStartRequested = false
    private var previewGeneration = 0
    private var fadeRunnable: Runnable? = null
    private var fadeGeneration = 0
    private var crossfadeResumePending = false
    // A cancelled audible fade restores outgoing gain through a guarded envelope.
    private var cancelRestoreRunnable: Runnable? = null
    private var cancelRestoreGeneration = 0
    private var lastCrossfadeInterruptionReason: String? = null
    private var lastCrossfadeInterruptionProgress: Float? = null
    private var lastCrossfadeInterruptionElapsedRealtimeMs: Long = 0L
    private var lastCrossfadeInterruptionActivePositionMs: Long = 0L
    private var lastCrossfadeInterruptionIncomingPositionMs: Long = 0L
    private val crossfadeClock = Media3CrossfadeClock()
    private var crossfadeStatus = "idle"
    private var pendingCrossfadeDurationMs: Long? = null
    @Volatile private var crossfadeCurve: String = "linear"
    private var activeCrossfadeCurve: String = "linear"
    // A standby decoder must not remain indefinitely in preparing/buffering.
    // The generation fence prevents a retired deck timing out a newer preload.
    private var standbyPrepareTimeout: Runnable? = null
    private var standbyPrepareGeneration = 0
    // The ramp is deliberately not started until the incoming deck reports
    // isPlaying. ExoPlayer's play() request can precede audible output startup.
    private var startingCrossfadeDurationMs: Long? = null
    private var activeDeckId = "A"
    private var djDualDeckMode = false
    private var djCrossfaderPosition = 0.5f
    private var djDeckGainA = 1f
    private var djDeckGainB = 1f
    private var suppressDjPeerPauseDeckId: String? = null

    private data class DjLoopState(
        val expectedMediaId: String,
        val range: Media3DjLoopRange,
        // null preserves the manual DJ loop's existing infinite-repeat behavior.
        var remainingAutomaticRepeats: Int? = null,
        var triggerMessage: PlayerMessage? = null,
        var boundaryMessage: PlayerMessage? = null,
    )

    // Loop state follows physical A/B identity across canonical deck promotion.
    private val djLoops = mutableMapOf<String, DjLoopState>()
    // Mailboxes follow physical A/B identity across canonical-player promotion.
    private val djScratchMailboxes = mapOf(
        "A" to DjScratchControlMailbox(),
        "B" to DjScratchControlMailbox(),
    )
    // The sink playback-head clock is the only permitted source for a future
    // release-tail splice boundary; ExoPlayer currentPosition may be decoder-ahead.
    private val timestampedSinksByDeck = ConcurrentHashMap<String, TimestampedDjAudioSink>()

    /** Remove and permanently invalidate a sink before its physical player is released. */
    private fun retireTimestampedSink(deckId: String) {
        timestampedSinksByDeck.remove(deckId)?.retire()
    }

    private val scratchOutputRouteGeneration = DjScratchOutputRouteGeneration()
    private val djScratchReleaseOwnership = DjScratchReleaseTailOwnership()
    private lateinit var djScratchReleaseLifecycle: DjScratchReleaseLifecycle
    private lateinit var djScratchReleaseScratchBuffer: ByteBuffer
    private val djScratchReleaseHost = object : DjScratchReleaseLifecycle.Host {
        override fun isCurrentMedia(deckId: String, mediaId: String): Boolean =
            runOnMainBlocking { !isDestroyed && playerForPhysicalDeck(deckId)?.currentMediaItem?.mediaId == mediaId }

        override fun setScratchGain(deckId: String, gain: Float): Boolean =
            runOnMainBlocking { !isDestroyed && setDjScratchGain(deckId, gain) }

        override fun restoreScratchGain(deckId: String, gain: Float): Boolean =
            runOnMainBlocking { !isDestroyed && restoreDjScratchGain(deckId, gain) }

        override fun currentScratchGain(deckId: String): Float? =
            runOnMainBlocking { if (isDestroyed) null else djScratchGainByDeck[deckId] }

        override fun seekTo(deckId: String, positionMs: Long, expectedMediaId: String): Boolean =
            runOnMainBlocking {
                val player = playerForPhysicalDeck(deckId) ?: return@runOnMainBlocking false
                if (player.currentMediaItem?.mediaId != expectedMediaId ||
                    !player.isCurrentMediaItemSeekable || positionMs < 0L
                ) return@runOnMainBlocking false
                player.seekTo(positionMs)
                true
            }
    }
    private var djScratchReleaseGeneration = 0L
    @Volatile private var djScratchReleaseDeckId: String? = null
    @Volatile private var djScratchReleaseMediaId: String? = null
    @Volatile private var djScratchReleaseSeekTimestampSequence: Long? = null
    // One worker serializes transfer, hardware-drain monitoring and abort cleanup;
    // the main looper remains independent for the seek and timestamp-alignment poll.
    private val scratchReleaseExecutor: ExecutorService = Executors.newSingleThreadExecutor { task ->
        Thread(task, "ResonateScratchRelease").apply { isDaemon = true }
    }

    // Random-access scratch PCM is decoded away from Media3's audio callback.
    // This is a prefetch layer only; renderer consumption remains separately guarded.
    // Keep random-access scratch decoding serialized. Parallel MediaCodec work can
    // starve the live playback decoder on low-memory/low-core Android devices.
    private val scratchWindowExecutor: ExecutorService = Executors.newSingleThreadExecutor { task ->
        Thread(task, "ResonateScratchWindow").apply { isDaemon = true }
    }
    private val scratchWindowDecoder by lazy { DjScratchMediaExtractorWindowDecoder(this) }
    private val scratchWindowUris = ConcurrentHashMap<String, Uri>()
    private val scratchWindowSourcesDelegate = lazy {
        listOf("A", "B").associate { deckId ->
            val source = DjScratchTrackPcmWindowSource(
                worker = scratchWindowExecutor,
                decoder = DjScratchTrackPcmWindowSource.Decoder { trackKey, centerUs, durationUs ->
                    val uri = scratchWindowUris[trackKey] ?: return@Decoder null
                    scratchWindowDecoder.decode(uri, trackKey, centerUs, durationUs)
                },
            )
            DspEngineSinkHook.setScratchWindowSource(deckId, source)
            deckId to source
        }
    }
    private val scratchWindowSources by scratchWindowSourcesDelegate
    private val scratchWindowTrackKeys = ConcurrentHashMap<String, String>()
    @Volatile private var scratchReleaseTransferInFlight = false
    @Volatile private var scratchReleaseTransferThread: Thread? = null
    @Volatile private var scratchReleaseDrainThread: Thread? = null
    @Volatile private var scratchReleaseDrainInFlight = false
    @Volatile private var scratchReleaseAbortPending = false
    @Volatile private var scratchReleaseAbortGeneration = -1L
    private var scratchReleaseRampRunnable: Runnable? = null
    private var scratchReleaseAlignmentRunnable: Runnable? = null
    private var scratchReleaseRequestTimeoutRunnable: Runnable? = null
    private val scratchAudioDeviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) {
            scratchOutputRouteGeneration.onOutputDevicesChanged()
            abortDjScratchReleaseCapture()
        }

        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) {
            scratchOutputRouteGeneration.onOutputDevicesChanged()
            abortDjScratchReleaseCapture()
        }
    }
    private fun <T> runOnMainBlocking(action: () -> T): T {
        if (Looper.myLooper() == mainHandler.looper) return action()
        val task = java.util.concurrent.FutureTask(java.util.concurrent.Callable<T> { action() })
        check(mainHandler.post(task)) { "Media3 service looper is unavailable" }
        return task.get()
    }

    private fun standbyDeckId(): String = if (activeDeckId == "A") "B" else "A"

    private fun cancelStandbyPrepareTimeout() {
        standbyPrepareGeneration++
        standbyPrepareTimeout?.let(mainHandler::removeCallbacks)
        standbyPrepareTimeout = null
    }

    private fun armStandbyPrepareTimeout(deck: ExoPlayer) {
        cancelStandbyPrepareTimeout()
        val generation = standbyPrepareGeneration
        val timeout = Runnable {
            if (generation != standbyPrepareGeneration || isDestroyed ||
                standbyPlayer !== deck ||
                crossfadeStatus !in setOf("preparing", "waiting_ready")
            ) return@Runnable

            if (deck.playbackState == Player.STATE_READY) {
                crossfadeStatus = "ready"
                val pendingDuration = pendingCrossfadeDurationMs
                if (pendingDuration != null && activePlayer.isPlaying) {
                    pendingCrossfadeDurationMs = null
                    beginCrossfade(pendingDuration)
                }
                return@Runnable
            }
            abortIncomingCrossfade("incoming_prepare_timeout")
        }
        standbyPrepareTimeout = timeout
        mainHandler.postDelayed(timeout, STANDBY_PREPARE_TIMEOUT_MS)
    }
    // Media3 focus handling stays disabled until the provider has restored its
    // queue and observation streams and explicitly commits the handoff. Focus
    // is acquired only after a play request; service startup must not interrupt
    // another app.
    // Media3's built-in focus manager is deliberately disabled. Resonate owns
    // one explicit AudioManager request so selected interruption rules cannot be
    // bypassed by ExoPlayer's automatic focus-gain resume behavior.
    private var media3AudioFocusEnabled = false
    private var nativeAudioFocusGranted = false
    private var nativeAudioFocusRequest: android.media.AudioFocusRequest? = null
    private var handlingNativeFocusEvent = false
    private var focusWasActivePlaying = false
    private var focusWasStandbyPlaying = false
    private var nativeTransientFocusLossPending = false
    private var explicitUserFocusReleasePending = false
    private val audioFocusPolicy = Media3AudioFocusPolicy()
    private val nativeAudioFocusListener = AudioManager.OnAudioFocusChangeListener { change ->
        mainHandler.post { handleNativeAudioFocusChange(change) }
    }

    // All Media3 output gain changes pass through one policy. Focus ducking is
    // an independent factor so DSP/user gain updates cannot erase system duck.
    private val gainPolicy = Media3GainPolicy()
    // Per-physical-deck scratch handoff attenuation is composed here, never by
    // writing ExoPlayer.volume from the scratch transport path.
    private val djScratchGainByDeck = mutableMapOf("A" to 1f, "B" to 1f)

    // Native audio underrun telemetry is counter-only: no PCM/audio content is
    // captured. Counts are cumulative for the lifetime of this service.
    private val audioDiagnosticsLock = Any()
    private val audioUnderrunCounts = mutableMapOf("A" to 0, "B" to 0)
    @Volatile private var lastUnderrunDeck: String? = null
    @Volatile private var lastUnderrunBufferSizeFrames: Int = 0
    @Volatile private var lastUnderrunBufferSizeMs: Long = 0L
    @Volatile private var lastUnderrunElapsedSinceFeedMs: Long = 0L
    @Volatile private var lastUnderrunElapsedRealtimeMs: Long = 0L
    @Volatile private var lastUnderrunContext: Map<String, Any?> = emptyMap()
    @Volatile private var lastMediaTransitionDeckId: String? = null
    @Volatile private var lastMediaTransitionMediaId: String? = null
    @Volatile private var lastMediaTransitionReason: Int = -1
    @Volatile private var lastMediaTransitionElapsedRealtimeMs: Long = 0L

    fun audioDiagnosticsState(): Map<String, Any?> = synchronized(audioDiagnosticsLock) {
        mapOf(
            "underrunCountA" to (audioUnderrunCounts["A"] ?: 0),
            "underrunCountB" to (audioUnderrunCounts["B"] ?: 0),
            "lastUnderrunDeck" to lastUnderrunDeck,
            "lastUnderrunBufferSizeFrames" to lastUnderrunBufferSizeFrames,
            "lastUnderrunBufferSizeMs" to lastUnderrunBufferSizeMs,
            "lastUnderrunElapsedSinceFeedMs" to lastUnderrunElapsedSinceFeedMs,
            "lastUnderrunElapsedRealtimeMs" to lastUnderrunElapsedRealtimeMs,
            "lastUnderrunContext" to lastUnderrunContext,
            "scratchOutputRouteGeneration" to scratchOutputRouteGeneration.snapshot(),
            "scratchAudioEnabled" to ENABLE_DJ_SCRATCH_AUDIO,
            "scratchOutputContractA" to scratchOutputContract("A")?.let { contract ->
                mapOf("sampleRate" to contract.sampleRate, "channelCount" to contract.channelCount,
                    "pcmEncoding" to contract.pcmEncoding, "audioSessionId" to contract.audioSessionId,
                    "routeDeviceId" to contract.routeDeviceId, "routeGeneration" to contract.routeGeneration,
                    "processingChainId" to contract.processingChainId)
            },
            "scratchOutputContractB" to scratchOutputContract("B")?.let { contract ->
                mapOf("sampleRate" to contract.sampleRate, "channelCount" to contract.channelCount,
                    "pcmEncoding" to contract.pcmEncoding, "audioSessionId" to contract.audioSessionId,
                    "routeGeneration" to contract.routeGeneration, "processingChainId" to contract.processingChainId)
            },
            "scratchActualRouteA" to scratchActualOutputRoute("A")?.let { route ->
                mapOf("routeDeviceId" to route.routeDeviceId, "audioSessionId" to route.audioSessionId,
                    "sampleRate" to route.sampleRate, "channelCount" to route.channelCount,
                    "pcmEncoding" to route.pcmEncoding, "tunneling" to route.tunneling, "offload" to route.offload)
            },
            "scratchActualRouteB" to scratchActualOutputRoute("B")?.let { route ->
                mapOf("routeDeviceId" to route.routeDeviceId, "audioSessionId" to route.audioSessionId,
                    "sampleRate" to route.sampleRate, "channelCount" to route.channelCount,
                    "pcmEncoding" to route.pcmEncoding, "tunneling" to route.tunneling, "offload" to route.offload)
            },
            "scratchAudibleMediaTimeUsA" to scratchAudibleMediaPositionUs("A"),
            "scratchAudibleMediaTimeUsB" to scratchAudibleMediaPositionUs("B"),
            "scratchDeckA" to DspEngineSinkHook.scratchDiagnostics("A"),
            "scratchDeckB" to DspEngineSinkHook.scratchDiagnostics("B"),
        )
    }

    /** Actual selected output route, resilient to the brief A/B promotion gap. */
    internal fun activeOutputRouteSnapshot(): Map<String, Any?>? = runOnMainBlocking {
        val selected = DjScratchAudioTrackRoute.selectCanonicalRoute(
            activeDeckId = activeDeckId,
            routeA = timestampedSinksByDeck["A"]?.actualSelectedOutputRoute(),
            routeB = timestampedSinksByDeck["B"]?.actualSelectedOutputRoute(),
        ) ?: return@runOnMainBlocking null
        val (deckId, route) = selected
        mapOf(
            "deckId" to deckId,
            "routeDeviceId" to route.routeDeviceId,
            "deviceType" to route.routeDeviceType,
            "deviceName" to route.routeDeviceName,
        )
    }

    /** Actual AudioTrack route for a physical deck; null until Android resolves it. */
    internal fun scratchActualOutputRoute(deckId: String): DjScratchAudioTrackRoute.Snapshot? =
        if (deckId == "A" || deckId == "B") timestampedSinksByDeck[deckId]?.actualOutputRoute() else null

    /** Media3 playback-head media time for a physical deck; null until the sink clock is valid. */
    internal fun scratchAudibleMediaPositionUs(deckId: String): Long? =
        if (deckId == "A" || deckId == "B") {
            timestampedSinksByDeck[deckId]?.audibleMediaPositionUs()
        } else {
            null
        }

    /**
     * Exact handoff contract. Capture format must match the initialized Media3
     * AudioTrack and Android's currently selected route; unresolved or changing
     * output routes are not eligible for ownership transfer.
     */
    internal fun scratchOutputContract(deckId: String): DjScratchReleaseTailOwnership.OutputContract? =
        runOnMainBlocking { scratchOutputContractOnMain(deckId) }

    private fun scratchOutputContractOnMain(deckId: String): DjScratchReleaseTailOwnership.OutputContract? {
        if (deckId != "A" && deckId != "B") return null
        val player = when {
            !::activePlayer.isInitialized -> null
            deckId == activeDeckId -> activePlayer
            deckId == standbyDeckId() -> standbyPlayer
            else -> null
        } ?: return null
        val captureFormat = DspEngineSinkHook.releaseTailPcmFormat(deckId) ?: return null
        val route = scratchActualOutputRoute(deckId) ?: return null
        val sessionId = player.audioSessionId
        val routeGeneration = scratchOutputRouteGeneration.snapshot()
        if (sessionId <= 0 || route.audioSessionId != sessionId ||
            route.routeDeviceId <= 0 || route.sampleRate != captureFormat.first ||
            route.channelCount != captureFormat.second ||
            route.pcmEncoding != C.ENCODING_PCM_16BIT ||
            route.tunneling || route.offload
        ) return null
        return DjScratchReleaseTailOwnership.OutputContract(
            sampleRate = captureFormat.first,
            channelCount = captureFormat.second,
            pcmEncoding = C.ENCODING_PCM_16BIT,
            audioSessionId = sessionId,
            routeDeviceId = route.routeDeviceId,
            routeGeneration = routeGeneration,
            processingChainId = "resonate-post-dsp-pcm16-v1",
        )
    }

    /**
     * Begin a bounded post-DSP release-tail capture for the exact physical deck
     * and media occurrence. This is capture preparation only: it does not mute
     * Media3, transfer AudioTrack ownership, seek, or enable audible scratching.
     */
    internal fun beginDjScratchReleaseCapture(deckId: String, expectedMediaId: String): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") || expectedMediaId.isBlank() ||
            crossfadeStatus in setOf("starting", "fading") ||
            djScratchReleaseDeckId != null || scratchReleaseAbortPending || scratchReleaseDrainInFlight
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (!player.isPlaying || player.currentMediaItem?.mediaId != expectedMediaId) return false
        val output = scratchOutputContract(deckId) ?: return false
        val nextGeneration = djScratchReleaseGeneration + 1L
        if (nextGeneration <= 0L ||
            !DspEngineSinkHook.beginReleaseTailCapture(deckId)
        ) return false
        if (!djScratchReleaseOwnership.beginCapture(nextGeneration, expectedMediaId, output) ||
            !djScratchReleaseLifecycle.begin(nextGeneration, deckId, expectedMediaId)
        ) {
            DspEngineSinkHook.abortReleaseTailCapture(deckId)
            djScratchReleaseOwnership.abort(nextGeneration + 1L)
            return false
        }
        djScratchReleaseGeneration = nextGeneration
        djScratchReleaseDeckId = deckId
        djScratchReleaseMediaId = expectedMediaId
        return true
    }

    /** Seal the captured tail and publish its frame count to the ownership ledger. */
    internal fun sealDjScratchReleaseCapture(deckId: String, expectedMediaId: String): DjScratchReleaseTailBuffer? {
        if (djScratchReleaseDeckId != deckId || djScratchReleaseMediaId != expectedMediaId) return null
        val currentMediaMatches = runOnMainBlocking {
            playerForPhysicalDeck(deckId)?.currentMediaItem?.mediaId == expectedMediaId
        }
        if (!currentMediaMatches) {
            abortDjScratchReleaseCapture()
            return null
        }
        val tail = DspEngineSinkHook.sealReleaseTailCapture(deckId)
        if (tail == null || !tail.isSealed || !tail.hasValidTimestamps ||
            !djScratchReleaseOwnership.seal(djScratchReleaseGeneration, tail.availableFrames)
        ) {
            abortDjScratchReleaseCapture()
            return null
        }
        return tail
    }

    /**
     * Complete the capture-to-renderer ownership transfer for one release.
     *
     * This is a control-plane operation and must never be called from an
     * AudioProcessor callback. It seals the bounded post-DSP tail, revalidates
     * the exact AudioTrack/session/route contract, then silences Media3 through
     * the canonical gain owner before the independent renderer is opened.
     */
    internal fun transferDjScratchReleaseTail(
        deckId: String,
        expectedMediaId: String,
    ): DjScratchReleaseLifecycle.Result {
        if (Looper.myLooper() == mainHandler.looper) return DjScratchReleaseLifecycle.Result.REJECTED
        if (djScratchReleaseDeckId != deckId || djScratchReleaseMediaId != expectedMediaId ||
            djScratchReleaseOwnership.snapshot().phase != DjScratchReleaseTailOwnership.Phase.CAPTURING ||
            !::djScratchReleaseLifecycle.isInitialized
        ) return DjScratchReleaseLifecycle.Result.REJECTED

        val initial = runOnMainBlocking {
            val player = playerForPhysicalDeck(deckId) ?: return@runOnMainBlocking null
            val output = scratchOutputContractOnMain(deckId) ?: return@runOnMainBlocking null
            if (player.currentMediaItem?.mediaId != expectedMediaId) return@runOnMainBlocking null
            Triple(output, player.volume.coerceIn(0f, 1f), player.audioSessionId)
        } ?: run {
            abortDjScratchReleaseCapture()
            return DjScratchReleaseLifecycle.Result.ABORTED
        }

        // Sealing waits for any in-flight post-DSP writer, so it belongs on this worker.
        val tail = sealDjScratchReleaseCapture(deckId, expectedMediaId)
            ?: return DjScratchReleaseLifecycle.Result.ABORTED
        val currentOutput = runOnMainBlocking {
            val player = playerForPhysicalDeck(deckId) ?: return@runOnMainBlocking null
            if (player.currentMediaItem?.mediaId != expectedMediaId ||
                player.audioSessionId != initial.third
            ) return@runOnMainBlocking null
            scratchOutputContractOnMain(deckId)
        }
        if (currentOutput == null || currentOutput != initial.first || Thread.currentThread().isInterrupted) {
            abortDjScratchReleaseCapture()
            return DjScratchReleaseLifecycle.Result.ABORTED
        }
        val rendererContract = DjScratchPcmReleaseRenderer.Contract(
            sampleRate = currentOutput.sampleRate,
            channelCount = currentOutput.channelCount,
            audioSessionId = currentOutput.audioSessionId,
            routeDeviceId = currentOutput.routeDeviceId,
            routeGeneration = currentOutput.routeGeneration,
            deckVolume = initial.second,
            processingChainId = currentOutput.processingChainId,
        )
        val result = djScratchReleaseLifecycle.transferSealedTail(
            host = djScratchReleaseHost,
            output = currentOutput,
            rendererContract = rendererContract,
            tail = tail,
            scratchBuffer = djScratchReleaseScratchBuffer,
        )
        if (result != DjScratchReleaseLifecycle.Result.READY_FOR_RELEASE || Thread.currentThread().isInterrupted) {
            abortDjScratchReleaseCapture()
            return DjScratchReleaseLifecycle.Result.ABORTED
        }
        return result
    }

    internal fun transferDjScratchReleaseTailAsync(
        deckId: String,
        expectedMediaId: String,
        callback: (DjScratchReleaseLifecycle.Result) -> Unit,
    ): Boolean {
        if (Looper.myLooper() != mainHandler.looper || scratchReleaseAbortPending ||
            scratchReleaseTransferInFlight || scratchReleaseDrainInFlight ||
            djScratchReleaseDeckId != deckId || djScratchReleaseMediaId != expectedMediaId ||
            djScratchReleaseOwnership.snapshot().phase != DjScratchReleaseTailOwnership.Phase.CAPTURING ||
            !::djScratchReleaseLifecycle.isInitialized
        ) return false
        scratchReleaseTransferInFlight = true
        scratchReleaseExecutor.submit {
            scratchReleaseTransferThread = Thread.currentThread()
            val result = try {
                transferDjScratchReleaseTail(deckId, expectedMediaId)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                DjScratchReleaseLifecycle.Result.ABORTED
            } catch (_: Throwable) {
                DjScratchReleaseLifecycle.Result.ABORTED
            }
            try {
                if (result != DjScratchReleaseLifecycle.Result.READY_FOR_RELEASE &&
                    djScratchReleaseDeckId == deckId
                ) abortDjScratchReleaseCapture()
            } finally {
                // Do not leak cancellation to the next task on this executor.
                if (Thread.currentThread().isInterrupted) Thread.interrupted()
                scratchReleaseTransferThread = null
            }
            if (result == DjScratchReleaseLifecycle.Result.READY_FOR_RELEASE) {
                val generation = djScratchReleaseGeneration
                scratchReleaseDrainInFlight = true
                scratchReleaseExecutor.execute {
                    scratchReleaseDrainThread = Thread.currentThread()
                    val drainResult = try {
                        if (scratchReleaseAbortPending ||
                            generation != djScratchReleaseGeneration ||
                            djScratchReleaseDeckId != deckId
                        ) {
                            val cleanupGeneration = maxOf(scratchReleaseAbortGeneration, generation + 1L)
                            abortScratchReleaseLifecycle(cleanupGeneration)
                            DjScratchReleaseLifecycle.Result.ABORTED
                        } else {
                            djScratchReleaseLifecycle.awaitRendererDrain(djScratchReleaseHost)
                        }
                    } catch (_: InterruptedException) {
                        Thread.currentThread().interrupt()
                        DjScratchReleaseLifecycle.Result.ABORTED
                    } catch (_: Throwable) {
                        DjScratchReleaseLifecycle.Result.ABORTED
                    } finally {
                        scratchReleaseDrainInFlight = false
                        scratchReleaseDrainThread = null
                    }
                    mainHandler.post {
                        if (isDestroyed || generation != djScratchReleaseGeneration ||
                            djScratchReleaseDeckId != deckId
                        ) return@post
                        when (drainResult) {
                            DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS -> {
                                scratchReleaseAlignmentRunnable?.let(mainHandler::removeCallbacks)
                                scratchReleaseAlignmentRunnable = null
                                if (scratchReleaseRampRunnable == null) startDjScratchReleaseCrossfadeRamp()
                            }
                            DjScratchReleaseLifecycle.Result.ABORTED -> abortDjScratchReleaseCapture()
                            else -> Unit
                        }
                    }
                }
            }
            scratchReleaseTransferInFlight = false
            mainHandler.post {
                if (!isDestroyed) {
                    if (result == DjScratchReleaseLifecycle.Result.READY_FOR_RELEASE) {
                        val expectedGeneration = djScratchReleaseGeneration
                        val timeout = Runnable {
                            if (!isDestroyed && expectedGeneration == djScratchReleaseGeneration &&
                                djScratchReleaseDeckId == deckId &&
                                djScratchReleaseSeekTimestampSequence == null
                            ) abortDjScratchReleaseCapture()
                        }
                        scratchReleaseRequestTimeoutRunnable?.let(mainHandler::removeCallbacks)
                        scratchReleaseRequestTimeoutRunnable = timeout
                        mainHandler.postDelayed(timeout, 2_000L)
                    }
                    callback(result)
                }
            }
        }
        return true
    }

    /**
     * Freeze the platter's media-time cursor and issue the single seek owned by
     * DjScratchReleaseHandoff. The caller must first complete the sealed-tail
     * transfer, which establishes the Media3 silence barrier.
     */
    internal fun requestDjScratchRelease(deckId: String, expectedMediaId: String, cursorMediaTimeUs: Long): DjScratchReleaseLifecycle.Result {
        // A render fault means audible playback has already recovered to the live Media3
        // decoder. Never seek back to the stale platter cursor that caused the fault.
        val safeReleaseCursorMediaTimeUs = if (DspEngineSinkHook.isScratchRenderFaulted(deckId)) {
            timestampedSinksByDeck[deckId]?.audibleMediaPositionUs() ?: run {
                abortDjScratchReleaseCapture()
                return DjScratchReleaseLifecycle.Result.ABORTED
            }
        } else {
            cursorMediaTimeUs
        }
        if (djScratchReleaseDeckId != deckId || djScratchReleaseMediaId != expectedMediaId ||
            !djScratchReleaseOwnership.canRequestRelease(
                djScratchReleaseGeneration,
                expectedMediaId,
            )
        ) return DjScratchReleaseLifecycle.Result.REJECTED
        val observation = DspEngineSinkHook.scratchSourceTimestampObservation(deckId)
            ?: run {
                abortDjScratchReleaseCapture()
                return DjScratchReleaseLifecycle.Result.ABORTED
            }
        djScratchReleaseSeekTimestampSequence = observation.sequence
        val result = djScratchReleaseLifecycle.requestRelease(djScratchReleaseHost, safeReleaseCursorMediaTimeUs)
        if (result == DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT) {
            scratchReleaseRequestTimeoutRunnable?.let(mainHandler::removeCallbacks)
            scratchReleaseRequestTimeoutRunnable = null
            startDjScratchReleaseAlignmentPolling()
        } else {
            djScratchReleaseSeekTimestampSequence = null
            // A rejected seek after tail transfer must not leave Media3 muted
            // or the independent renderer holding ownership. Retire only this
            // exact gesture; a stale command for another deck/track cannot
            // cancel a newer scratch generation.
            if (djScratchReleaseDeckId == deckId &&
                djScratchReleaseMediaId == expectedMediaId
            ) {
                abortDjScratchReleaseCapture()
            }
        }
        return result
    }

    /**
     * Feed post-seek source PTS from the timestamp processor into the release
     * alignment gate. Decoder-ahead timestamps are ignored until one falls
     * within the handoff's 20 ms tolerance of the frozen cursor.
     */
    internal fun observeDjScratchReleasePcm(deckId: String, expectedMediaId: String): DjScratchReleaseLifecycle.Result {
        if (djScratchReleaseDeckId != deckId || djScratchReleaseMediaId != expectedMediaId) {
            return DjScratchReleaseLifecycle.Result.REJECTED
        }
        val observation = DspEngineSinkHook.scratchSourceTimestampObservation(deckId)
            ?: return DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT
        val seekSequence = djScratchReleaseSeekTimestampSequence
            ?: return DjScratchReleaseLifecycle.Result.REJECTED
        if (observation.sequence <= seekSequence) {
            return DjScratchReleaseLifecycle.Result.WAITING_FOR_PCM_ALIGNMENT
        }
        val result = djScratchReleaseLifecycle.observePostSeekPcm(
            host = djScratchReleaseHost,
            mediaId = expectedMediaId,
            presentationTimeUs = observation.presentationTimeUs,
            audibleMediaPositionUs = scratchAudibleMediaPositionUs(deckId),
        )
        if (result == DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS &&
            scratchReleaseRampRunnable == null
        ) startDjScratchReleaseCrossfadeRamp()
        return result
    }

    /** Advance the complementary renderer/Media3 gain ramp after PCM alignment. */
    internal fun advanceDjScratchReleaseCrossfade(progress: Float): DjScratchReleaseLifecycle.Result {
        val result = djScratchReleaseLifecycle.advanceCrossfade(djScratchReleaseHost, progress)
        if (result == DjScratchReleaseLifecycle.Result.COMPLETE ||
            result == DjScratchReleaseLifecycle.Result.ABORTED
        ) {
            scratchReleaseRampRunnable?.let(mainHandler::removeCallbacks)
            scratchReleaseRampRunnable = null
            djScratchReleaseDeckId = null
            djScratchReleaseMediaId = null
            djScratchReleaseSeekTimestampSequence = null
        }
        return result
    }

    /** Poll the atomic sink observation on main until a fresh aligned block arrives. */
    private fun startDjScratchReleaseAlignmentPolling() {
        if (Looper.myLooper() != mainHandler.looper || scratchReleaseAlignmentRunnable != null) return
        val generation = djScratchReleaseGeneration
        val startedAtMs = SystemClock.elapsedRealtime()
        val timeoutMs = 3_000L
        val poll = object : Runnable {
            override fun run() {
                if (isDestroyed || generation != djScratchReleaseGeneration ||
                    djScratchReleaseDeckId == null
                ) {
                    scratchReleaseAlignmentRunnable = null
                    return
                }
                val result = djScratchReleaseAlignmentResult()
                when (result) {
                    DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS,
                    DjScratchReleaseLifecycle.Result.COMPLETE,
                    DjScratchReleaseLifecycle.Result.ABORTED,
                    DjScratchReleaseLifecycle.Result.REJECTED -> {
                        scratchReleaseAlignmentRunnable = null
                    }
                    else -> {
                        if (SystemClock.elapsedRealtime() - startedAtMs >= timeoutMs) {
                            scratchReleaseAlignmentRunnable = null
                            abortDjScratchReleaseCapture()
                        } else {
                            mainHandler.postDelayed(this, 8L)
                        }
                    }
                }
            }
        }
        scratchReleaseAlignmentRunnable = poll
        mainHandler.post(poll)
    }

    private fun djScratchReleaseAlignmentResult(): DjScratchReleaseLifecycle.Result {
        val deck = djScratchReleaseDeckId ?: return DjScratchReleaseLifecycle.Result.REJECTED
        val media = djScratchReleaseMediaId ?: return DjScratchReleaseLifecycle.Result.REJECTED
        return observeDjScratchReleasePcm(deck, media)
    }

    /** Service-owned 240 ms gain ramp after the timestamp gate confirms alignment. */
    private fun startDjScratchReleaseCrossfadeRamp() {
        if (Looper.myLooper() != mainHandler.looper || scratchReleaseRampRunnable != null) return
        val generation = djScratchReleaseGeneration
        val startedAtMs = SystemClock.elapsedRealtime()
        val durationMs = 240L
        val ramp = object : Runnable {
            override fun run() {
                if (isDestroyed || generation != djScratchReleaseGeneration ||
                    djScratchReleaseDeckId == null
                ) {
                    scratchReleaseRampRunnable = null
                    return
                }
                val progress = ((SystemClock.elapsedRealtime() - startedAtMs).toFloat() /
                    durationMs.toFloat()).coerceIn(0f, 1f)
                val result = advanceDjScratchReleaseCrossfade(progress)
                if (result == DjScratchReleaseLifecycle.Result.CROSSFADE_IN_PROGRESS && progress < 1f) {
                    mainHandler.postDelayed(this, 16L)
                } else {
                    scratchReleaseRampRunnable = null
                }
            }
        }
        scratchReleaseRampRunnable = ramp
        mainHandler.post(ramp)
    }

    private fun abortScratchReleaseLifecycle(generation: Long) {
        if (!::djScratchReleaseLifecycle.isInitialized) {
            djScratchReleaseOwnership.abort(generation)
            return
        }
        djScratchReleaseLifecycle.abort(djScratchReleaseHost, generation)
        if (scratchReleaseAbortGeneration <= generation) scratchReleaseAbortPending = false
    }

    /** Discard capture/ownership on route, media, transport or service invalidation. */
    internal fun abortDjScratchReleaseCapture() {
        val deck = djScratchReleaseDeckId
        val phase = djScratchReleaseOwnership.snapshot().phase
        val shouldAbortLifecycle = deck != null || phase !in setOf(
            DjScratchReleaseTailOwnership.Phase.IDLE,
            DjScratchReleaseTailOwnership.Phase.DRAINED,
            DjScratchReleaseTailOwnership.Phase.ABORTED,
        )
        val nextGeneration = maxOf(djScratchReleaseGeneration + 1L, 1L)
        djScratchReleaseGeneration = nextGeneration
        if (deck != null) {
            DspEngineSinkHook.abortReleaseTailCapture(deck)
            djScratchMailboxes[deck]?.clear()
        } else {
            // Live PCM scratching can run without a release-tail capture (for
            // example, on the single-deck console). Cancellation must still
            // retire any active platter mailbox or the audio thread can keep
            // rendering an orphaned scratch cursor.
            djScratchMailboxes.values.forEach { mailbox ->
                if (mailbox.snapshot()?.active == true) mailbox.clear()
            }
        }
        djScratchReleaseDeckId = null
        djScratchReleaseMediaId = null
        djScratchReleaseSeekTimestampSequence = null
        scratchReleaseRampRunnable?.let(mainHandler::removeCallbacks)
        scratchReleaseRampRunnable = null
        scratchReleaseAlignmentRunnable?.let(mainHandler::removeCallbacks)
        scratchReleaseAlignmentRunnable = null
        scratchReleaseRequestTimeoutRunnable?.let(mainHandler::removeCallbacks)
        scratchReleaseRequestTimeoutRunnable = null

        if (!shouldAbortLifecycle) return
        scratchReleaseAbortPending = true
        scratchReleaseAbortGeneration = nextGeneration
        // Interrupt any blocking AudioTrack write/drain. Cleanup itself is
        // serialized behind that transfer so lifecycle locks never block main.
        scratchReleaseTransferThread?.interrupt()
        scratchReleaseDrainThread?.interrupt()
        if (::djScratchReleaseLifecycle.isInitialized) {
            runCatching {
                scratchReleaseExecutor.execute {
                    djScratchReleaseLifecycle.abort(djScratchReleaseHost, nextGeneration)
                    if (scratchReleaseAbortGeneration == nextGeneration) {
                        scratchReleaseAbortPending = false
                    }
                }
            }
        } else {
            djScratchReleaseOwnership.abort(nextGeneration)
            scratchReleaseAbortPending = false
        }
    }

    private fun applyDeckVolumes() {
        if (!::activePlayer.isInitialized) return
        val standby = standbyPlayer
        val transitionOwnsGain = crossfadeStatus == "starting" ||
            crossfadeStatus == "fading" || cancelRestoreRunnable != null
        if (djDualDeckMode && standby != null && !transitionOwnsGain) {
            val (deckAGain, deckBGain) = Media3DjCrossfaderPolicy.gainsForPosition(djCrossfaderPosition)
            val activeId = activeDeckId
            val standbyId = standbyDeckId()
            val activeGain = if (activeId == "A") deckAGain else deckBGain
            val standbyGain = if (standbyId == "A") deckAGain else deckBGain
            val activeChannelGain = if (activeId == "A") djDeckGainA else djDeckGainB
            val standbyChannelGain = if (standbyId == "A") djDeckGainA else djDeckGainB
            activePlayer.volume = gainPolicy.djDeckVolume(
                activeGain, activeChannelGain, djScratchGainByDeck[activeId] ?: 1f,
                gainPolicy.activeDjPairGain,
            )
            standby.volume = gainPolicy.djDeckVolume(
                standbyGain, standbyChannelGain, djScratchGainByDeck[standbyId] ?: 1f,
                gainPolicy.standbyDjPairGain,
            )
            return
        }
        activePlayer.volume = gainPolicy.activeVolume(djScratchGainByDeck[activeDeckId] ?: 1f)
        standby?.let {
            it.volume = gainPolicy.standbyVolume(djScratchGainByDeck[standbyDeckId()] ?: 1f)
        }
    }

    /** Enter the persistent two-deck policy without changing the canonical queue. */
    fun enableDjDualDeckMode(): Boolean {
        if (!::activePlayer.isInitialized || isDestroyed ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        // A Player preload is not a DJ deck queue. Retire it before promoting
        // the same physical standby player into the persistent DJ lifecycle.
        if (standbyPlayer != null || crossfadeStatus in setOf("preparing", "waiting_ready", "ready")) {
            clearPreload("enter_dj_dual_deck_mode")
        }
        if ((standbyPlayer?.mediaItemCount ?: 0) > 0) return false
        val standby = standbyPlayer ?: newPlayer(
            handleAudioFocus = false,
            deckId = standbyDeckId(),
        ).also { standbyPlayer = it }
        djDualDeckMode = true
        djCrossfaderPosition = 0.5f
        djDeckGainA = 1f
        djDeckGainB = 1f
        djScratchGainByDeck["A"] = 1f
        djScratchGainByDeck["B"] = 1f
        standby.setAudioAttributes(audioAttributes(), false)
        standby.setHandleAudioBecomingNoisy(false)
        standby.pause()
        DspEngineSinkHook.suspendDeck(standbyDeckId())
        applyDeckVolumes()
        return true
    }

    /** Exit persistent DJ mixing and retire only the non-canonical deck. */
    fun disableDjDualDeckMode(): Boolean {
        if (!djDualDeckMode) return true
        if (crossfadeStatus in setOf("starting", "fading")) return false
        // DJ channel EQ must never leak into the canonical Player after exit.
        if (!DspEngineRegistry.clearDjEqOverlay("A") ||
            !DspEngineRegistry.clearDjEqOverlay("B") ||
            !DspEngineRegistry.clearDjDeckFilter("A") ||
            !DspEngineRegistry.clearDjDeckFilter("B")) return false
        clearDjDeckLoopInternal("A")
        clearDjDeckLoopInternal("B")
        abortDjScratchReleaseCapture()
        djScratchMailboxes.values.forEach { it.clear() }
        djDualDeckMode = false
        djDeckGainA = 1f
        djDeckGainB = 1f
        djScratchGainByDeck["A"] = 1f
        djScratchGainByDeck["B"] = 1f
        val retiringDeckId = standbyDeckId()
        val standby = standbyPlayer
        standbyPlayer = null
        if (standby != null) {
            runCatching { standby.pause(); standby.stop(); standby.clearMediaItems() }
            DspEngineRegistry.setDeckTrack(retiringDeckId, null)
            DspEngineSinkHook.suspendDeck(retiringDeckId)
            DspEngineSinkHook.forgetDeck(retiringDeckId)
            retireTimestampedSink(retiringDeckId)
            standby.release()
        }
        // Clearing the DJ queues suspends both physical DSP processors.
        // The canonical player survives mode exit, so explicitly reactivate its
        // processor even when it is already physical deck A. Without this,
        // returning to Player on A leaves playback in PCM pass-through and the
        // live DSP meter registry empty until the service is rebuilt.
        DspEngineRegistry.setActiveDeck(activeDeckId)
        DspEngineSinkHook.activateDeck(activeDeckId)
        cancelCrossfadeGainRestore()
        gainPolicy.resetDecks()
        applyDeckVolumes()
        crossfadeStatus = "idle"
        return true
    }

    /** Operator-owned physical A/B crossfader; automation never calls this. */
    fun setDjCrossfader(position: Float): Boolean {
        if (!::activePlayer.isInitialized || !djDualDeckMode) return false
        val standby = standbyPlayer
        if (!Media3DjCrossfaderPolicy.canApply(
                position = position,
                djDualDeckMode = djDualDeckMode,
                activeHasMedia = activePlayer.mediaItemCount > 0,
                standbyHasMedia = standby?.mediaItemCount?.let { it > 0 } == true,
                transitionOwnsGain = crossfadeStatus in setOf("starting", "fading"),
            )
        ) return false
        djCrossfaderPosition = position
        applyDeckVolumes()
        return true
    }

    /** Operator-owned channel gain (0 = mute, 1 = unity); independent of crossfader. */
    fun setDjDeckChannelGain(deckId: String, gain: Float): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") ||
            !gain.isFinite() || gain !in 0f..1f ||
            (gain < 1f && crossfadeStatus in setOf("starting", "fading"))
        ) return false
        if (deckId == "A") djDeckGainA = gain else djDeckGainB = gain
        applyDeckVolumes()
        return true
    }

    /**
     * Updates the off-thread decoder identity and coalesces a PCM window request.
     * Live rendering remains on validated rolling history until cache-backed
     * rendering has its own miss/recovery semantics.
     */
    private fun prefetchScratchPcmWindow(deckId: String, mediaItem: MediaItem?, centerUs: Long) {
        if (deckId !in setOf("A", "B") || centerUs < 0L) return
        val uri = mediaItem?.localConfiguration?.uri
        val mediaId = mediaItem?.mediaId
        if (uri == null || mediaId.isNullOrBlank() ||
            uri.scheme !in setOf("content", "file", "android.resource")
        ) {
            invalidateScratchPcmWindow(deckId)
            return
        }
        val trackKey = "$deckId|$mediaId|$uri"
        val previousTrackKey = scratchWindowTrackKeys.put(deckId, trackKey)
        if (previousTrackKey != trackKey) {
            // Retire the previous URI as well as its decoded window. Without
            // this removal, every track change leaves another content URI
            // strongly referenced for the lifetime of the playback service.
            previousTrackKey?.let(scratchWindowUris::remove)
            scratchWindowUris[trackKey] = uri
            scratchWindowSources[deckId]?.setTrack(trackKey)
        }
        scratchWindowSources[deckId]?.request(centerUs)
    }

    private fun invalidateScratchPcmWindow(deckId: String) {
        scratchWindowTrackKeys.remove(deckId)?.let(scratchWindowUris::remove)
        scratchWindowSources[deckId]?.setTrack(null)
    }

    private fun playerForPhysicalDeck(deckId: String): ExoPlayer? = when {
        deckId == activeDeckId -> activePlayer
        deckId == standbyDeckId() -> standbyPlayer
        else -> null
    }

    /** Rebind the single MediaSession/focus owner to the requested physical deck. */
    private fun promoteDjCanonicalDeck(deckId: String): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B")) return false
        if (deckId == activeDeckId) return true
        val target = standbyPlayer ?: return false
        val outgoing = activePlayer
        val outgoingDeckId = activeDeckId
        // Manual deck promotion changes which physical deck owns the live
        // transport. Retire both platter commands before swapping player roles;
        // a drag cancelled by the UI must never keep scratching the old deck.
        abortDjScratchReleaseCapture()
        djScratchMailboxes.values.forEach { it.clear() }
        activePlayer = target
        standbyPlayer = outgoing
        activeDeckId = deckId
        target.setAudioAttributes(
            audioAttributes(),
            AudioOutputPolicy.handlesAudioFocus(
                isCanonicalActiveDeck = true,
                focusHandlingEnabled = media3AudioFocusEnabled,
            ),
        )
        target.setHandleAudioBecomingNoisy(AudioOutputPolicy.handlesBecomingNoisy(true))
        outgoing.setAudioAttributes(audioAttributes(), false)
        outgoing.setHandleAudioBecomingNoisy(false)
        DspEngineRegistry.setActiveDeck(deckId)
        if (target.isPlaying) DspEngineSinkHook.activateDeck(deckId)
        if (outgoing.isPlaying) DspEngineSinkHook.activateDeck(outgoingDeckId)
        else DspEngineSinkHook.suspendDeck(outgoingDeckId)
        mediaSession?.setPlayer(target)
        applyDeckVolumes()
        return true
    }

    /** Replace only the selected physical deck's queue; the other deck is untouched. */
    fun loadDjDeck(deckId: String, items: List<MediaItem>, startIndex: Int): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") || items.isEmpty() ||
            startIndex !in items.indices || items.any { it.localConfiguration?.uri == null } ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (djScratchReleaseDeckId == deckId) abortDjScratchReleaseCapture()
        clearDjDeckLoopInternal(deckId)
        djScratchMailboxes[deckId]?.clear()
        val peerDeckId = if (deckId == "A") "B" else "A"
        val peer = playerForPhysicalDeck(peerDeckId)
        return try {
            if (player === activePlayer && player.playWhenReady) {
                suppressDjPeerPauseDeckId = deckId
            }
            player.pause()
            player.stop()
            player.clearMediaItems()
            // Tempo/pitch belongs to the loaded track, not the physical deck.
            // A replacement track starts neutral without changing its partner.
            player.playbackParameters = Media3DeckPlaybackParametersPolicy.forNewTrack()
            DspEngineRegistry.setDeckTrack(deckId, null)
            player.setMediaItems(items, startIndex, 0L)
            player.prepare()
            DspEngineSinkHook.suspendDeck(deckId)
            if (player === activePlayer && peer?.isPlaying == true) {
                suppressDjPeerPauseDeckId = null
                promoteDjCanonicalDeck(peerDeckId)
                setAudioFocusHandling(true)
            }
            true
        } catch (_: Exception) {
            suppressDjPeerPauseDeckId = null
            false
        }
    }

    /** Play one physical deck; the playing deck becomes the sole focus owner. */
    fun playDjDeck(deckId: String): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") ||
            isCommunicationActive() || crossfadeStatus in setOf("starting", "fading")
        ) return false
        val target = playerForPhysicalDeck(deckId) ?: return false
        if (target.mediaItemCount == 0 ||
            !Media3DeckTransportPolicy.canStart(target.playbackState)
        ) return false
        if (!promoteDjCanonicalDeck(deckId) || !setAudioFocusHandling(true)) return false
        val player = activePlayer
        DspEngineSinkHook.activateDeck(deckId)
        return try {
            if (Media3DeckTransportPolicy.shouldRestartFromBeginning(player.playbackState)) {
                player.seekTo(djLoops[deckId]?.range?.startMs ?: 0L)
            }
            player.play()
            true
        } catch (_: Exception) {
            DspEngineSinkHook.suspendDeck(deckId)
            false
        }
    }

    /** Pause one physical deck; the other deck continues unless system transport owns the pause. */
    fun pauseDjDeck(deckId: String): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        val wasCanonical = player === activePlayer
        val peerDeckId = if (deckId == "A") "B" else "A"
        val peer = playerForPhysicalDeck(peerDeckId)
        if (wasCanonical && player.playWhenReady) suppressDjPeerPauseDeckId = deckId
        return try {
            player.pause()
            djScratchMailboxes[deckId]?.snapshot()?.let { snapshot ->
                djScratchMailboxes[deckId]?.clear(snapshot.mediaId)
            }
            DspEngineSinkHook.suspendDeck(deckId)
            if (wasCanonical && peer?.isPlaying == true) {
                suppressDjPeerPauseDeckId = null
                promoteDjCanonicalDeck(peerDeckId)
                setAudioFocusHandling(true)
            }
            true
        } catch (_: Exception) {
            suppressDjPeerPauseDeckId = null
            false
        }
    }

    /** Apply tempo/pitch to one physical deck without changing its partner. */
    fun setDjDeckPlaybackParameters(deckId: String, speed: Float, pitch: Float): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        val parameters = Media3DeckPlaybackParametersPolicy.create(speed, pitch) ?: return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (player.mediaItemCount == 0) return false
        return try {
            player.playbackParameters = parameters
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Clear only the named physical deck while preserving the partner. */
    fun clearDjDeck(deckId: String): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        clearDjDeckLoopInternal(deckId)
        djScratchMailboxes[deckId]?.clear()
        djScratchGainByDeck[deckId] = 1f
        applyDeckVolumes()
        val wasCanonical = player === activePlayer
        val peerDeckId = if (deckId == "A") "B" else "A"
        val peer = playerForPhysicalDeck(peerDeckId)
        if (wasCanonical && player.playWhenReady) suppressDjPeerPauseDeckId = deckId
        return try {
            player.pause()
            player.stop()
            player.clearMediaItems()
            DspEngineRegistry.setDeckTrack(deckId, null)
            DspEngineSinkHook.suspendDeck(deckId)
            if (wasCanonical && peer?.isPlaying == true) {
                suppressDjPeerPauseDeckId = null
                promoteDjCanonicalDeck(peerDeckId)
                setAudioFocusHandling(true)
            }
            true
        } catch (_: Exception) {
            suppressDjPeerPauseDeckId = null
            false
        }
    }

    /** Seek only the named physical deck, with duration and identity checked natively. */
    fun seekDjDeck(deckId: String, positionMs: Long, expectedMediaId: String): Boolean {
        if (deckId !in setOf("A", "B") ||
            (!djDualDeckMode && deckId != activeDeckId) ||
            positionMs < 0L || expectedMediaId.isBlank() ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (player.currentMediaItem?.mediaId != expectedMediaId ||
            player.mediaItemCount == 0
        ) return false
        val duration = player.duration
        if (duration != C.TIME_UNSET && positionMs > duration) return false
        return try {
            djScratchMailboxes[deckId]?.snapshot()?.let { snapshot ->
                djScratchMailboxes[deckId]?.clear(snapshot.mediaId)
            }
            val loop = djLoops[deckId]
            if (loop != null && (positionMs < loop.range.startMs || positionMs >= loop.range.endMs)) {
                clearDjDeckLoopInternal(deckId)
            } else if (loop != null) {
                loop.boundaryMessage?.cancel()
                loop.boundaryMessage = null
            }
            player.seekTo(positionMs)
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Set the scratch handoff attenuation for one physical deck.
     *
     * This is deliberately only a gain primitive: it does not enable scratch
     * rendering. The service's canonical gain composer remains the sole owner
     * of ExoPlayer.volume, so master/channel/crossfader changes remain intact.
     */
    fun setDjScratchGain(deckId: String, gain: Float): Boolean {
        if (deckId !in setOf("A", "B") ||
            (!djDualDeckMode && deckId != activeDeckId) ||
            playerForPhysicalDeck(deckId) == null ||
            !gain.isFinite() || gain !in 0f..1f ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        djScratchGainByDeck[deckId] = gain
        applyDeckVolumes()
        return true
    }

    /**
     * Recovery-only restoration of the previous scratch factor. A deck
     * crossfade may own the current envelope, but it must not prevent cleanup
     * from removing stale scratch attenuation. applyDeckVolumes composes the
     * restored factor with the transition's existing gain policy.
     */
    private fun restoreDjScratchGain(deckId: String, gain: Float): Boolean {
        if (deckId !in setOf("A", "B") ||
            !gain.isFinite() || gain !in 0f..1f
        ) return false
        djScratchGainByDeck[deckId] = gain
        applyDeckVolumes()
        return true
    }

    /**
     * Live-scratch readiness is based on the configured Media3 PCM processor,
     * not the optional AudioTrack release-tail handoff. That handoff is needed
     * only for gapless release; it must not block audible platter control in a
     * single-deck console session or on a route that cannot be independently
     * reopened by AudioTrack.
     */
    fun isDjScratchControlReady(deckId: String, expectedMediaId: String): Boolean {
        if (!ENABLE_DJ_SCRATCH_AUDIO ||
            deckId !in setOf("A", "B") ||
            (!djDualDeckMode && deckId != activeDeckId) ||
            expectedMediaId.isBlank() ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (player.mediaItemCount == 0 || player.currentMediaItem?.mediaId != expectedMediaId ||
            !player.isPlaying
        ) return false
        if (djScratchMailboxes[deckId] == null) return false
        // A configured ring is not enough: the audible sink clock must resolve
        // inside warmed, monotonic timestamped PCM history before Flutter starts
        // the platter gesture. This prevents a false-ready seek fallback.
        val audibleAnchorUs = scratchAudibleMediaPositionUs(deckId) ?: return false
        return DspEngineSinkHook.isLiveScratchReady(deckId, audibleAnchorUs)
    }

    /** Read the exact timestamped PCM cursor while the current media occurrence owns it. */
    fun getDjScratchCursorMediaTimeUs(deckId: String, expectedMediaId: String): Long? {
        if (!ENABLE_DJ_SCRATCH_AUDIO || deckId !in setOf("A", "B") ||
            expectedMediaId.isBlank()
        ) return null
        val player = playerForPhysicalDeck(deckId) ?: return null
        if (player.currentMediaItem?.mediaId != expectedMediaId) return null
        val snapshot = djScratchMailboxes[deckId]?.snapshot()
        if (snapshot?.active == true) {
            if (snapshot.mediaId != expectedMediaId) return null
            // Prefer the live PCM cursor once rendering has established it.
            // Before the first scratch block, anchor to Media3's audible sink
            // clock rather than the Flutter/player polling position.
            DspEngineSinkHook.scratchCursorMediaTimeUs(deckId)?.let { return it }
        }
        if (snapshot != null && snapshot.mediaId != expectedMediaId) return null
        return timestampedSinksByDeck[deckId]?.audibleMediaPositionUs()
    }

    /** The catch-up seek starts after the tail is queued; hardware drain runs concurrently. */
    fun isDjScratchReleaseDrained(deckId: String, expectedMediaId: String): Boolean {
        if (deckId !in setOf("A", "B") || expectedMediaId.isBlank()) return false
        return djScratchReleaseDeckId == deckId &&
            djScratchReleaseMediaId == expectedMediaId &&
            djScratchReleaseOwnership.snapshot().phase ==
                DjScratchReleaseTailOwnership.Phase.DRAINED
    }

    /** True while the selected scratch release still owns the PCM/AudioTrack handoff. */
    fun isDjScratchReleaseInFlight(deckId: String, expectedMediaId: String): Boolean {
        if (deckId !in setOf("A", "B") || expectedMediaId.isBlank()) return false
        return (djScratchReleaseDeckId == deckId && djScratchReleaseMediaId == expectedMediaId) ||
            scratchReleaseAbortPending
    }

    /** Publish validated platter control to the scratch renderer for one physical deck. */
    fun setDjScratchControl(
        deckId: String,
        expectedMediaId: String,
        active: Boolean,
        velocity: Double,
        anchorMediaTimeUs: Long,
    ): Boolean {
        if (!ENABLE_DJ_SCRATCH_AUDIO) return false
        if (deckId !in setOf("A", "B") ||
            (!djDualDeckMode && deckId != activeDeckId) ||
            expectedMediaId.isBlank() || crossfadeStatus in setOf("starting", "fading")
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (player.mediaItemCount == 0 ||
            player.currentMediaItem?.mediaId != expectedMediaId ||
            !canAcceptDjScratchControl(player.playWhenReady, player.playbackState) || anchorMediaTimeUs < 0L
        ) return false
        val mailbox = djScratchMailboxes[deckId] ?: return false
        val currentControl = mailbox.snapshot()
        // The first touch must start on warmed PCM. Once this same track already
        // owns an active scratch generation, however, allow the platter cursor to
        // move beyond the currently cached window. Publishing that newer anchor
        // is what requests the next track-wide PCM window; rejecting it here
        // creates a deadlock where the renderer needs a window it cannot request.
        val continuingSameTrackScratch = active &&
            currentControl?.active == true &&
            currentControl.mediaId == expectedMediaId
        if (active && !continuingSameTrackScratch &&
            !DspEngineSinkHook.isLiveScratchReady(deckId, anchorMediaTimeUs)
        ) return false
        // This processor runs before Media3's Sonic/AudioTrack speed stage.
        // Compensate the cursor rate so downstream playback speed does not
        // multiply the operator's requested audible platter rate a second time.
        val cursorVelocity = if (active) {
            DjScratchSpeedMapping.cursorVelocity(
                platterVelocity = velocity,
                downstreamPlaybackSpeed = player.playbackParameters.speed,
            ) ?: return false
        } else {
            1.0
        }
        val published = mailbox.publish(
            mediaId = expectedMediaId,
            active = active,
            velocity = cursorVelocity,
            anchorMediaTimeUs = anchorMediaTimeUs,
        )
        if (published && active) {
            prefetchScratchPcmWindow(deckId, player.currentMediaItem, anchorMediaTimeUs)
        }
        return published
    }

    /** Activate a native A/B loop on the selected physical deck. */
    fun setDjDeckLoopRange(
        deckId: String,
        startMs: Long,
        endMs: Long,
        expectedMediaId: String,
    ): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") ||
            expectedMediaId.isBlank() || crossfadeStatus in setOf("starting", "fading")
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (player.mediaItemCount == 0 ||
            player.currentMediaItem?.mediaId != expectedMediaId ||
            !player.isCurrentMediaItemSeekable
        ) return false
        val duration = player.duration.takeIf { it != C.TIME_UNSET && it > 0L }
        val range = Media3DjLoopPolicy.create(startMs, endMs, duration) ?: return false
        clearDjDeckLoopInternal(deckId)
        val loop = DjLoopState(expectedMediaId, range)
        djLoops[deckId] = loop
        if (player.currentPosition < range.startMs || player.currentPosition >= range.endMs) {
            player.seekTo(range.startMs)
        }
        armDjLoopBoundary(deckId, player, loop, allowPastEnd = false)
        return true
    }

    /**
     * Schedule a bounded automatic loop on the canonical playback deck.
     *
     * Unlike manual DJ A/B loops, this works in ordinary automatic playback,
     * is tied to the active physical deck + media occurrence, and never repeats
     * indefinitely. The trigger is delivered by ExoPlayer's playback-position
     * clock (not a Handler timer).
     */
    fun setAutomaticDjLoopRange(
        deckId: String,
        startMs: Long,
        endMs: Long,
        triggerAtMs: Long,
        repeatCount: Int,
        expectedMediaId: String,
    ): Boolean {
        if (deckId !in setOf("A", "B") || deckId != activeDeckId ||
            expectedMediaId.isBlank() || !Media3AutomaticDjLoopPolicy.isValidRepeatCount(repeatCount) ||
            crossfadeStatus in setOf("starting", "fading") ||
            !::activePlayer.isInitialized
        ) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (!player.isPlaying || player.mediaItemCount == 0 ||
            player.currentMediaItem?.mediaId != expectedMediaId ||
            !player.isCurrentMediaItemSeekable
        ) return false
        val duration = player.duration.takeIf { it != C.TIME_UNSET && it > 0L }
        val range = Media3DjLoopPolicy.create(startMs, endMs, duration) ?: return false
        if (triggerAtMs !in range.startMs..range.endMs ||
            player.currentPosition > range.endMs
        ) return false

        val existingLoop = djLoops[deckId]
        // Never replace or mutate a manually-created infinite A/B loop.
        if (existingLoop != null && existingLoop.remainingAutomaticRepeats == null) return false
        clearAutomaticDjLoopInternal(deckId)
        val loop = DjLoopState(
            expectedMediaId = expectedMediaId,
            range = range,
            remainingAutomaticRepeats = repeatCount,
        )
        djLoops[deckId] = loop
        if (player.currentPosition >= triggerAtMs) {
            if (player.currentPosition < range.startMs || player.currentPosition >= range.endMs) {
                clearDjDeckLoopInternal(deckId)
                return false
            }
            armDjLoopBoundary(deckId, player, loop, allowPastEnd = false)
        } else {
            val trigger = object : PlayerMessage.Target {
                override fun handleMessage(messageType: Int, payload: Any?) {
                    loop.triggerMessage = null
                    if (djLoops[deckId] !== loop ||
                        playerForPhysicalDeck(deckId) !== player ||
                        activeDeckId != deckId ||
                        crossfadeStatus in setOf("starting", "fading") ||
                        player.currentMediaItem?.mediaId != expectedMediaId ||
                        !player.isPlaying
                    ) {
                        clearAutomaticDjLoopInternal(deckId)
                        return
                    }
                    armDjLoopBoundary(deckId, player, loop, allowPastEnd = false)
                }
            }
            loop.triggerMessage = player.createMessage(trigger)
                .setLooper(player.applicationLooper)
                .setPosition(player.currentMediaItemIndex, triggerAtMs)
                .setDeleteAfterDelivery(true)
                .send()
        }
        return true
    }

    /** Remove only an automatic loop; manual DJ loop state is never affected. */
    private fun clearAutomaticDjLoopInternal(deckId: String) {
        val loop = djLoops[deckId] ?: return
        if (loop.remainingAutomaticRepeats == null) return
        loop.triggerMessage?.cancel()
        loop.boundaryMessage?.cancel()
        djLoops.remove(deckId)
    }

    /** Disable and forget the selected physical deck's loop points. */
    fun clearDjDeckLoop(deckId: String): Boolean {
        if (!djDualDeckMode || deckId !in setOf("A", "B") ||
            crossfadeStatus in setOf("starting", "fading")
        ) return false
        clearDjDeckLoopInternal(deckId)
        return true
    }

    private fun clearDjDeckLoopInternal(deckId: String) {
        djLoops.remove(deckId)?.let { loop ->
            loop.triggerMessage?.cancel()
            loop.boundaryMessage?.cancel()
        }
    }

    private fun armDjLoopBoundary(
        deckId: String,
        player: ExoPlayer,
        loop: DjLoopState,
        allowPastEnd: Boolean,
    ) {
        if (djLoops[deckId] !== loop || playerForPhysicalDeck(deckId) !== player ||
            player.currentMediaItem?.mediaId != loop.expectedMediaId ||
            player.currentMediaItemIndex < 0
        ) return
        if (player.currentPosition >= loop.range.endMs) {
            if (allowPastEnd && player.isPlaying) {
                player.seekTo(loop.range.startMs)
            }
            return
        }
        loop.boundaryMessage?.cancel()
        val target = object : PlayerMessage.Target {
            override fun handleMessage(messageType: Int, payload: Any?) {
                loop.boundaryMessage = null
                if (djLoops[deckId] !== loop ||
                    playerForPhysicalDeck(deckId) !== player ||
                    player.currentMediaItem?.mediaId != loop.expectedMediaId
                ) return
                if (!player.isPlaying) return
                if (Media3DjLoopPolicy.shouldWrap(
                        loopActive = true,
                        expectedMediaId = loop.expectedMediaId,
                        currentMediaId = player.currentMediaItem?.mediaId,
                        positionMs = player.currentPosition,
                        endMs = loop.range.endMs,
                    )
                ) {
                    val repeatsLeft = loop.remainingAutomaticRepeats
                    if (!Media3AutomaticDjLoopPolicy.shouldRepeat(repeatsLeft)) {
                        clearDjDeckLoopInternal(deckId)
                    } else {
                        loop.remainingAutomaticRepeats =
                            Media3AutomaticDjLoopPolicy.remainingAfterWrap(repeatsLeft)
                        // The player's seek-discontinuity callback re-arms the
                        // next native boundary after the playback thread accepts it.
                        player.seekTo(loop.range.startMs)
                    }
                } else {
                    armDjLoopBoundary(deckId, player, loop, allowPastEnd = true)
                }
            }
        }
        loop.boundaryMessage = player.createMessage(target)
            .setLooper(player.applicationLooper)
            .setPosition(player.currentMediaItemIndex, loop.range.endMs)
            .setDeleteAfterDelivery(true)
            .send()
    }


    /**
     * Plays a short auxiliary sound without changing the canonical MediaSession
     * player, queue, playback state, or focus owner.
     */
    fun playAuxiliarySound(
        uri: Uri,
        volume: Float,
        startPositionMs: Long = 0L,
        endPositionMs: Long? = null,
    ): Boolean {
        if (isDestroyed || !uri.isHierarchical ||
            uri.scheme !in setOf("asset", "file", "content", "http", "https") ||
            !volume.isFinite() || volume !in 0f..1f || startPositionMs < 0L ||
            (endPositionMs != null && endPositionMs <= startPositionMs)
        ) return false
        val player = auxiliaryPlayer ?: ExoPlayer.Builder(this)
            .setMediaSourceFactory(DefaultMediaSourceFactory(this))
            .build()
            .also { created ->
                // DJ samples and echo taps are part of the music mix. Use
                // the media stream (not the notification/sonification stream)
                // so they follow the listener's media volume and output route.
                // Focus remains disabled: the canonical deck owns audio focus.
                created.setAudioAttributes(audioAttributes(), false)
                auxiliaryPlayer = created
            }
        return try {
            player.stop()
            player.clearMediaItems()
            auxiliaryBaseVolume = volume
            player.volume = auxiliaryBaseVolume
            val item = MediaItem.Builder()
                .setUri(uri)
                .setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(startPositionMs)
                        .apply { endPositionMs?.let { setEndPositionMs(it) } }
                        .build(),
                )
                .build()
            player.setMediaItem(item)
            player.prepare()
            player.play()
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Updates the active sample envelope without touching the music decks. */
    fun setAuxiliarySoundVolume(volume: Float): Boolean {
        if (!volume.isFinite() || volume !in 0f..1f) return false
        val player = auxiliaryPlayer ?: return false
        auxiliaryBaseVolume = volume
        player.volume = volume
        return true
    }

    /** Stops the current sample but keeps the reusable auxiliary player alive. */
    fun stopAuxiliarySound(): Boolean {
        val player = auxiliaryPlayer ?: return true
        return try {
            player.stop()
            player.clearMediaItems()
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Current auxiliary sample state for Flutter cue-completion tracking. */
    fun isAuxiliarySoundPlaying(): Boolean = auxiliaryPlayer?.isPlaying == true

    /** Plays spoken feedback on an isolated, focus-neutral Media3 player. */
    fun playVoiceCueSound(uri: Uri, volume: Float): Boolean {
        if (isDestroyed || !uri.isHierarchical ||
            uri.scheme !in setOf("asset", "file", "content", "http", "https") ||
            !volume.isFinite() || volume !in 0f..1f
        ) return false
        val player = voiceCuePlayer ?: ExoPlayer.Builder(this)
            .setMediaSourceFactory(DefaultMediaSourceFactory(this))
            .build()
            .also { created ->
                created.setAudioAttributes(audioAttributes(), false)
                voiceCuePlayer = created
            }
        return try {
            player.stop()
            player.clearMediaItems()
            player.volume = volume
            player.setMediaItem(MediaItem.fromUri(uri))
            player.prepare()
            player.play()
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Stops only spoken feedback; DJ samples and canonical decks are untouched. */
    fun stopVoiceCueSound(): Boolean {
        val player = voiceCuePlayer ?: return true
        return try {
            player.stop()
            player.clearMediaItems()
            true
        } catch (_: Exception) {
            false
        }
    }

    fun isVoiceCueSoundPlaying(): Boolean = voiceCuePlayer?.isPlaying == true

    /** Play an isolated two-track audition; canonical decks and focus remain untouched. */
    fun playTransitionPreview(
        outgoingUri: Uri,
        incomingUri: Uri,
        outgoingStartMs: Long,
        incomingStartMs: Long,
        durationMs: Long,
        strategy: String,
        mode: String,
        sfxUri: Uri? = null,
        sfxDurationMs: Long = 0L,
        sfxTriggerOffsetMs: Long = 0L,
        sfxGain: Float = 0.08f,
        sfxFadeInMs: Long = 80L,
        sfxFadeOutMs: Long = 300L,
    ): Boolean {
        fun supported(uri: Uri) = uri.isHierarchical &&
            uri.scheme in setOf("asset", "file", "content", "http", "https")
        val validSfx = sfxUri == null || (
            supported(sfxUri) && mode == "transition" &&
                sfxDurationMs in 1L..30_000L &&
                sfxTriggerOffsetMs in 0L until durationMs &&
                sfxGain.isFinite() && sfxGain in 0f..0.12f &&
                sfxFadeInMs in 0L..sfxDurationMs &&
                sfxFadeOutMs in 0L..sfxDurationMs &&
                sfxFadeInMs + sfxFadeOutMs <= sfxDurationMs
            )
        if (isDestroyed || mode !in setOf("transition", "outgoing", "incoming") ||
            strategy !in setOf("outroIntro", "phraseBlend", "breakdownDrop", "beatBlend", "energyBridge", "safeCrossfade") ||
            !supported(outgoingUri) || !supported(incomingUri) || !validSfx ||
            outgoingStartMs < 0L || incomingStartMs < 0L || durationMs !in 2000L..15000L ||
            outgoingStartMs > Long.MAX_VALUE - durationMs ||
            incomingStartMs > Long.MAX_VALUE - durationMs || isCommunicationActive() ||
            standbyPlayer != null || crossfadeStatus in setOf("preparing", "waiting_ready", "ready", "starting", "fading")
        ) return false

        stopTransitionPreview()
        val generation = previewGeneration
        return try {
            val outgoing = previewOutgoingPlayer ?: newPlayer(false, "preview_out")
                .also { previewOutgoingPlayer = it }
            val incoming = previewIncomingPlayer ?: newPlayer(false, "preview_in")
                .also { previewIncomingPlayer = it }
            val sfxPlayer = if (sfxUri != null) {
                previewSfxPlayer ?: ExoPlayer.Builder(this)
                    .setMediaSourceFactory(DefaultMediaSourceFactory(this))
                    .build()
                    .also { created ->
                        created.setAudioAttributes(audioAttributes(), false)
                        created.volume = 0f
                        previewSfxPlayer = created
                    }
            } else null

            DspEngineSinkHook.activateDeck("preview_out")
            DspEngineSinkHook.activateDeck("preview_in")
            outgoing.volume = if (mode == "incoming") 0f else 0.78f
            incoming.volume = if (mode == "outgoing") 0f else 0.78f
            previewStartRequested = false
            previewSfxPending = sfxUri != null
            previewSfxActive = false
            previewMusicComplete = false

            fun maybeBeginRamp() {
                val requiredDecksPlaying = Media3TransitionPreviewEnvelope.requiredDecksReady(
                    mode, outgoing.isPlaying, incoming.isPlaying,
                )
                if (generation != previewGeneration || !previewStartRequested ||
                    !requiredDecksPlaying || previewRampRunnable != null
                ) return
                previewPrepareTimeout?.let(mainHandler::removeCallbacks)
                previewPrepareTimeout = null
                val startedAt = android.os.SystemClock.elapsedRealtime()
                if (sfxPlayer != null && sfxUri != null) {
                    val startSfx = Runnable {
                        previewSfxStartRunnable = null
                        if (generation != previewGeneration) return@Runnable
                        if (previewMusicComplete) {
                            previewSfxPending = false
                            stopTransitionPreview()
                            return@Runnable
                        }
                        previewSfxPending = false
                        previewSfxActive = true
                        sfxPlayer.volume = 0f
                        sfxPlayer.play()
                        val sfxStartedAt = android.os.SystemClock.elapsedRealtime()
                        val sfxRamp = object : Runnable {
                            override fun run() {
                                if (generation != previewGeneration) return
                                val elapsed = android.os.SystemClock.elapsedRealtime() - sfxStartedAt
                                val gain = Media3TransitionPreviewSfxEnvelope.gain(
                                    elapsed,
                                    sfxDurationMs,
                                    sfxGain.toDouble(),
                                    sfxFadeInMs,
                                    sfxFadeOutMs,
                                )
                                sfxPlayer.volume = gain.toFloat()
                                if (elapsed >= sfxDurationMs) {
                                    sfxPlayer.volume = 0f
                                    runCatching { sfxPlayer.pause(); sfxPlayer.stop(); sfxPlayer.clearMediaItems() }
                                    previewSfxActive = false
                                    previewSfxRampRunnable = null
                                    if (generation == previewGeneration &&
                                        !Media3TransitionPreviewSfxEnvelope.shouldKeepPreviewAlive(
                                            previewMusicComplete,
                                            previewSfxPending,
                                            previewSfxActive,
                                        )
                                    ) {
                                        stopTransitionPreview()
                                    }
                                } else {
                                    mainHandler.postDelayed(this, 20L)
                                }
                            }
                        }
                        previewSfxRampRunnable = sfxRamp
                        mainHandler.post(sfxRamp)
                    }
                    previewSfxStartRunnable = startSfx
                    mainHandler.postDelayed(startSfx, sfxTriggerOffsetMs)
                }
                val ramp = object : Runnable {
                    override fun run() {
                        if (generation != previewGeneration) return
                        val progress = ((android.os.SystemClock.elapsedRealtime() - startedAt).toDouble() /
                            durationMs.toDouble()).coerceIn(0.0, 1.0)
                        val gains = Media3TransitionPreviewEnvelope.gains(strategy, progress, mode, crossfadeCurve)
                        outgoing.volume = (0.78 * gains.outgoing).toFloat()
                        incoming.volume = (0.78 * gains.incoming).toFloat()
                        if (progress >= 1.0) {
                            previewRampRunnable = null
                            previewMusicComplete = true
                            outgoing.pause()
                            outgoing.stop()
                            outgoing.clearMediaItems()
                            outgoing.volume = 0f
                            incoming.pause()
                            incoming.stop()
                            incoming.clearMediaItems()
                            incoming.volume = 0f
                            previewOutgoingListener?.let(outgoing::removeListener)
                            previewIncomingListener?.let(incoming::removeListener)
                            previewOutgoingListener = null
                            previewIncomingListener = null
                            DspEngineSinkHook.suspendDeck("preview_out")
                            DspEngineSinkHook.suspendDeck("preview_in")
                            // Keep canonical playback ducked until the optional
                            // SFX tail has finished; stopTransitionPreview restores it.
                            if (!Media3TransitionPreviewSfxEnvelope.shouldKeepPreviewAlive(
                                    previewMusicComplete,
                                    previewSfxPending,
                                    previewSfxActive,
                                )
                            ) {
                                stopTransitionPreview()
                            }
                        } else {
                            mainHandler.postDelayed(this, 20L)
                        }
                    }
                }
                previewRampRunnable = ramp
                mainHandler.post(ramp)
            }
            fun maybeStart() {
                val requiredDecksReady = Media3TransitionPreviewEnvelope.requiredDecksReady(
                    mode,
                    outgoing.playbackState == Player.STATE_READY,
                    incoming.playbackState == Player.STATE_READY,
                )
                val sfxReady = sfxPlayer == null || sfxPlayer.playbackState == Player.STATE_READY
                if (generation != previewGeneration || !requiredDecksReady ||
                    !sfxReady || previewStartRequested
                ) return
                previewStartRequested = true
                gainPolicy.setPreviewDuckGain(0.22f)
                applyDeckVolumes()
                outgoing.playWhenReady = mode != "incoming"
                incoming.playWhenReady = mode != "outgoing"
                maybeBeginRamp()
            }
            val outListener = object : Player.Listener {
                override fun onPlaybackStateChanged(playbackState: Int) { maybeStart() }
                override fun onIsPlayingChanged(isPlaying: Boolean) { maybeBeginRamp() }
                override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                    if (generation == previewGeneration) stopTransitionPreview()
                }
            }
            val inListener = object : Player.Listener {
                override fun onPlaybackStateChanged(playbackState: Int) { maybeStart() }
                override fun onIsPlayingChanged(isPlaying: Boolean) { maybeBeginRamp() }
                override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                    if (generation == previewGeneration) stopTransitionPreview()
                }
            }
            val sfxListener = if (sfxPlayer != null) object : Player.Listener {
                override fun onPlaybackStateChanged(playbackState: Int) { maybeStart() }
                override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                    if (generation == previewGeneration) stopTransitionPreview()
                }
            } else null
            previewOutgoingListener = outListener
            previewIncomingListener = inListener
            previewSfxListener = sfxListener
            outgoing.addListener(outListener)
            incoming.addListener(inListener)
            sfxListener?.let { sfxPlayer?.addListener(it) }
            if (mode != "incoming") {
                outgoing.setMediaItem(MediaItem.Builder().setUri(outgoingUri).setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder().setStartPositionMs(outgoingStartMs)
                        .setEndPositionMs(outgoingStartMs + durationMs).build(),
                ).build())
                outgoing.prepare()
            }
            if (mode != "outgoing") {
                incoming.setMediaItem(MediaItem.Builder().setUri(incomingUri).setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder().setStartPositionMs(incomingStartMs)
                        .setEndPositionMs(incomingStartMs + durationMs).build(),
                ).build())
                incoming.prepare()
            }
            if (sfxPlayer != null && sfxUri != null) {
                sfxPlayer.stop()
                sfxPlayer.clearMediaItems()
                sfxPlayer.volume = 0f
                sfxPlayer.setMediaItem(MediaItem.Builder().setUri(sfxUri).setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(0L)
                        .setEndPositionMs(sfxDurationMs)
                        .build(),
                ).build())
                sfxPlayer.prepare()
            }
            val timeout = Runnable {
                if (generation == previewGeneration && previewRampRunnable == null) {
                    stopTransitionPreview()
                }
            }
            previewPrepareTimeout = timeout
            mainHandler.postDelayed(timeout, 12000L)
            maybeStart()
            true
        } catch (_: Exception) {
            stopTransitionPreview()
            false
        }
    }

    /** Stop the audition and release both preview DSP handles and its SFX tail. */
    fun stopTransitionPreview(): Boolean {
        previewGeneration++
        previewRampRunnable?.let(mainHandler::removeCallbacks)
        previewRampRunnable = null
        previewPrepareTimeout?.let(mainHandler::removeCallbacks)
        previewPrepareTimeout = null
        previewSfxStartRunnable?.let(mainHandler::removeCallbacks)
        previewSfxStartRunnable = null
        previewSfxRampRunnable?.let(mainHandler::removeCallbacks)
        previewSfxRampRunnable = null
        previewSfxPending = false
        previewSfxActive = false
        previewMusicComplete = false
        previewStartRequested = false
        previewOutgoingPlayer?.let { p ->
            previewOutgoingListener?.let(p::removeListener)
            runCatching { p.pause(); p.stop(); p.clearMediaItems(); p.volume = 0f }
        }
        previewIncomingPlayer?.let { p ->
            previewIncomingListener?.let(p::removeListener)
            runCatching { p.pause(); p.stop(); p.clearMediaItems(); p.volume = 0f }
        }
        previewSfxPlayer?.let { p ->
            previewSfxListener?.let(p::removeListener)
            runCatching { p.pause(); p.stop(); p.clearMediaItems(); p.volume = 0f }
        }
        previewOutgoingListener = null
        previewIncomingListener = null
        previewSfxListener = null
        DspEngineSinkHook.suspendDeck("preview_out")
        DspEngineSinkHook.suspendDeck("preview_in")
        gainPolicy.setPreviewDuckGain(1f)
        applyDeckVolumes()
        return true
    }

    /** Current deck session for session-bound DSP/effects attachment. */
    fun activeAudioSessionId(): Int =
        if (::activePlayer.isInitialized) activePlayer.audioSessionId else 0

    /** Session of the prepared standby deck, for session-bound Android effects. */
    fun standbyAudioSessionId(): Int =
        standbyPlayer?.takeIf { it.mediaItemCount > 0 }?.audioSessionId ?: 0

    /** Physical A/B deck currently promoted as the canonical MediaSession player. */
    fun activeDeckId(): String = activeDeckId

    /** True while Android is in a phone, VoIP, or ringing communication mode. */
    fun isCommunicationActive(): Boolean {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
        val mode = audioManager.mode
        return AudioCommunicationGuard.isActive(mode)
    }

    /** Enables/disables Resonate's single explicit Android focus request. */
    fun setAudioFocusHandling(
        enabled: Boolean?,
        automationEnabled: Boolean? = null,
        level: Int? = null,
    ): Boolean {
        if (automationEnabled != null || level != null) {
            audioFocusPolicy.updateSettings(
                automationEnabled ?: audioFocusPolicy.automationEnabled,
                level ?: audioFocusPolicy.level,
            )
        }
        // A null enabled flag updates policy only. It intentionally preserves
        // the current AudioManager request and any in-flight interruption timer.
        if (enabled == null) return automationEnabled != null || level != null
        if (enabled) explicitUserFocusReleasePending = false
        if (enabled && isCommunicationActive()) {
            // Close the narrow race where communication mode is already active
            // but Android has not delivered its focus-loss callback yet. Keep
            // the request registered so Android can still deliver focus gain
            // after the call; the policy timer starts from this guard event.
            if (!nativeTransientFocusLossPending) {
                capturePlaybackBeforeFocusLoss()
                val wasPlaying = focusWasActivePlaying || focusWasStandbyPlaying
                val decision = audioFocusPolicy.onFocusLoss(
                    Media3AudioFocusPolicy.Loss.TRANSIENT,
                    wasPlaying,
                    SystemClock.elapsedRealtime(),
                )
                if (decision.restoreGain) {
                    gainPolicy.setSystemFocusDuckGain(1f)
                    applyDeckVolumes()
                }
                if (decision.pausePlayback) pauseDecksForFocus()
                nativeTransientFocusLossPending = true
            }
            nativeAudioFocusGranted = false
            return false
        }

        // ExoPlayer never owns focus. Android callbacks are handled below and
        // playback is resumed only when the policy explicitly grants permission.
        media3AudioFocusEnabled = false
        applyMedia3FocusDisabled()

        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (!enabled) {
            if (explicitUserFocusReleasePending) {
                explicitUserFocusReleasePending = false
                audioFocusPolicy.onUserTransportIntent()
                nativeTransientFocusLossPending = false
            } else if (nativeTransientFocusLossPending) {
                // The provider may relinquish a just-claimed focus request
                // after its post-request communication check. Keep the
                // interruption timer/request alive so focus gain can resume
                // according to the selected level.
                nativeAudioFocusGranted = false
                return true
            } else if (isCommunicationActive()) {
                // Record the communication-mode race even if Android's focus
                // callback has not reached this service yet.
                capturePlaybackBeforeFocusLoss()
                val decision = audioFocusPolicy.onFocusLoss(
                    Media3AudioFocusPolicy.Loss.TRANSIENT,
                    focusWasActivePlaying || focusWasStandbyPlaying,
                    SystemClock.elapsedRealtime(),
                )
                if (decision.restoreGain) {
                    gainPolicy.setSystemFocusDuckGain(1f)
                    applyDeckVolumes()
                }
                if (decision.pausePlayback) pauseDecksForFocus()
                nativeTransientFocusLossPending = true
                nativeAudioFocusGranted = false
                return true
            } else {
                audioFocusPolicy.onUserTransportIntent()
                nativeTransientFocusLossPending = false
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                nativeAudioFocusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
                nativeAudioFocusRequest = null
            } else {
                @Suppress("DEPRECATION")
                audioManager.abandonAudioFocus(nativeAudioFocusListener)
            }
            nativeAudioFocusGranted = false
            return true
        }
        if (nativeAudioFocusGranted) return true

        val result = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = android.media.AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(
                    android.media.AudioAttributes.Builder()
                        .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build(),
                )
                .setOnAudioFocusChangeListener(nativeAudioFocusListener, mainHandler)
                .setWillPauseWhenDucked(true)
                .setAcceptsDelayedFocusGain(false)
                .build()
            nativeAudioFocusRequest = request
            audioManager.requestAudioFocus(request)
        } else {
            @Suppress("DEPRECATION")
            audioManager.requestAudioFocus(
                nativeAudioFocusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN,
            )
        }
        nativeAudioFocusGranted = result == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (!nativeAudioFocusGranted) {
            nativeAudioFocusRequest = null
            return false
        }
        return true
    }

    private fun applyMedia3FocusDisabled() {
        if (::activePlayer.isInitialized) {
            activePlayer.setAudioAttributes(
                audioAttributes(),
                AudioOutputPolicy.handlesAudioFocus(
                    isCanonicalActiveDeck = true,
                    focusHandlingEnabled = false,
                ),
            )
        }
        standbyPlayer?.setAudioAttributes(
            audioAttributes(),
            AudioOutputPolicy.handlesAudioFocus(
                isCanonicalActiveDeck = false,
                focusHandlingEnabled = false,
            ),
        )
    }

    private fun handleNativeAudioFocusChange(change: Int) {
        if (isDestroyed) return
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK -> {
                nativeTransientFocusLossPending = false
                stopNonCanonicalAudioForFocusLoss()
                capturePlaybackBeforeFocusLoss()
                val wasPlaying = focusWasActivePlaying || focusWasStandbyPlaying
                val decision = audioFocusPolicy.onFocusLoss(
                    Media3AudioFocusPolicy.Loss.DUCK,
                    wasPlaying,
                    SystemClock.elapsedRealtime(),
                )
                decision.duckGain?.let { gain ->
                    gainPolicy.setSystemFocusDuckGain(gain)
                    applyDeckVolumes()
                }
                if (decision.pausePlayback) pauseDecksForFocus()
            }
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> {
                nativeAudioFocusGranted = false
                if (!nativeTransientFocusLossPending) {
                    capturePlaybackBeforeFocusLoss()
                    val decision = audioFocusPolicy.onFocusLoss(
                        Media3AudioFocusPolicy.Loss.TRANSIENT,
                        focusWasActivePlaying || focusWasStandbyPlaying,
                        SystemClock.elapsedRealtime(),
                    )
                    if (decision.restoreGain) {
                        gainPolicy.setSystemFocusDuckGain(1f)
                        applyDeckVolumes()
                    }
                    if (decision.pausePlayback) pauseDecksForFocus()
                    nativeTransientFocusLossPending = true
                }
            }
            AudioManager.AUDIOFOCUS_LOSS -> {
                nativeTransientFocusLossPending = false
                capturePlaybackBeforeFocusLoss()
                val decision = audioFocusPolicy.onFocusLoss(
                    Media3AudioFocusPolicy.Loss.PERMANENT,
                    focusWasActivePlaying || focusWasStandbyPlaying,
                    SystemClock.elapsedRealtime(),
                )
                if (decision.restoreGain) {
                    gainPolicy.setSystemFocusDuckGain(1f)
                    applyDeckVolumes()
                }
                if (decision.pausePlayback) pauseDecksForFocus()
                val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    nativeAudioFocusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
                    nativeAudioFocusRequest = null
                } else {
                    @Suppress("DEPRECATION")
                    audioManager.abandonAudioFocus(nativeAudioFocusListener)
                }
                nativeAudioFocusGranted = false
            }
            AudioManager.AUDIOFOCUS_GAIN -> {
                nativeTransientFocusLossPending = false
                nativeAudioFocusGranted = true
                val decision = audioFocusPolicy.onFocusGain(
                    SystemClock.elapsedRealtime(),
                    isCommunicationActive(),
                )
                if (decision.restoreGain) {
                    gainPolicy.setSystemFocusDuckGain(1f)
                    applyDeckVolumes()
                }
                if (decision.resumePlayback && !isCommunicationActive()) {
                    handlingNativeFocusEvent = true
                    try {
                        if (focusWasActivePlaying && ::activePlayer.isInitialized) {
                            activePlayer.play()
                        }
                        if (focusWasStandbyPlaying) {
                            val standby = standbyPlayer
                            if (standby != null) {
                                if (crossfadeStatus == "fading") {
                                    resumeCrossfade()
                                } else {
                                    standby.play()
                                }
                            }
                        }
                    } finally {
                        handlingNativeFocusEvent = false
                    }
                }
                focusWasActivePlaying = false
                focusWasStandbyPlaying = false
            }
        }
    }

    private fun capturePlaybackBeforeFocusLoss() {
        focusWasActivePlaying = ::activePlayer.isInitialized &&
            (activePlayer.isPlaying || activePlayer.playWhenReady)
        focusWasStandbyPlaying = standbyPlayer?.let { it.isPlaying || it.playWhenReady } == true
    }

    private fun stopNonCanonicalAudioForFocusLoss() {
        // Auxiliary DJ samples, voice cues, and isolated transition previews
        // do not own system focus. Retire them on any interruption so they
        // cannot continue at full volume over calls or other priority audio.
        stopAuxiliarySound()
        stopVoiceCueSound()
        stopTransitionPreview()
    }

    private fun pauseDecksForFocus() {
        if (!::activePlayer.isInitialized) return
        stopNonCanonicalAudioForFocusLoss()
        handlingNativeFocusEvent = true
        try {
            pauseCrossfade()
            activePlayer.pause()
            standbyPlayer?.pause()
        } finally {
            handlingNativeFocusEvent = false
        }
    }

    /** User pause/stop and external transport commands invalidate auto-resume. */
    fun cancelPendingFocusResumeForUserIntent() {
        explicitUserFocusReleasePending = true
        audioFocusPolicy.onUserTransportIntent()
        nativeTransientFocusLossPending = false
        focusWasActivePlaying = false
        focusWasStandbyPlaying = false
        gainPolicy.setSystemFocusDuckGain(1f)
        applyDeckVolumes()
    }

    fun setMasterVolume(value: Float): Boolean {
        if (!gainPolicy.setMasterVolume(value)) return false
        applyDeckVolumes()
        return true
    }

    /**
     * Keep transport policy identical on both decks. A prepared standby deck
     * can become active after crossfade, so updates must not leave it stale.
     */
    /**
     * Applies the operator-selected queue repeat policy to both physical A/B
     * players. Repeat One is a manual deck playback mode; it must not schedule
     * an automatic same-track DJ crossfade or promote the standby deck.
     */
    fun setRepeatMode(mode: Int): Boolean {
        if (mode != Player.REPEAT_MODE_OFF &&
            mode != Player.REPEAT_MODE_ONE &&
            mode != Player.REPEAT_MODE_ALL
        ) return false
        activePlayer.repeatMode = mode
        standbyPlayer?.repeatMode = mode
        return true
    }

    fun setPlaybackSpeed(speed: Float): Boolean {
        if (!speed.isFinite() || speed !in 0.5f..2.0f) return false
        return setDeckPlaybackSpeeds(active = speed, standby = speed)
    }

    /**
     * DJ transitions may need different rates on outgoing and incoming decks.
     * Keep the two values explicit so a standby correction never changes the
     * active deck or gets silently overwritten by a shared speed update.
     */
    /** Apply user pitch to both decks while preserving DJ/user playback rates. */
    fun setPlaybackPitch(pitch: Float): Boolean {
        if (!pitch.isFinite() || pitch !in 0.5f..2.0f) return false
        activePlayer.playbackParameters = PlaybackParameters(
            activePlayer.playbackParameters.speed, pitch,
        )
        standbyPlayer?.let {
            it.playbackParameters = PlaybackParameters(it.playbackParameters.speed, pitch)
        }
        return true
    }

    fun setDeckPlaybackSpeeds(active: Float, standby: Float): Boolean {
        if (!active.isFinite() || active !in 0.5f..2.0f ||
            !standby.isFinite() || standby !in 0.5f..2.0f
        ) return false
        activePlayer.playbackParameters = PlaybackParameters(active, activePlayer.playbackParameters.pitch)
        standbyPlayer?.let { it.playbackParameters = PlaybackParameters(standby, it.playbackParameters.pitch) }
        return true
    }

    /** Apply complete speed/pitch parameters to logical decks in one command. */
    fun setDeckPlaybackParameters(
        activeSpeed: Float,
        activePitch: Float,
        standbySpeed: Float,
        standbyPitch: Float,
    ): Boolean {
        val activeParameters = Media3DeckPlaybackParametersPolicy.create(activeSpeed, activePitch)
            ?: return false
        val standbyParameters = Media3DeckPlaybackParametersPolicy.create(standbySpeed, standbyPitch)
            ?: return false
        activePlayer.playbackParameters = activeParameters
        standbyPlayer?.playbackParameters = standbyParameters
        return true
    }

    fun setShuffleMode(enabled: Boolean): Boolean {
        activePlayer.shuffleModeEnabled = enabled
        standbyPlayer?.shuffleModeEnabled = enabled
        return true
    }

    /** Apply track leveling, DSP preamp, sleep fade and focus ducking together. */
    fun setDeckEqOverlay(deckRole: String, centersHz: DoubleArray, gainsDb: DoubleArray): Boolean =
        DspEngineRegistry.setTemporaryEqOverlay(deckRole, centersHz, gainsDb)

    fun clearDeckEqOverlay(deckRole: String): Boolean =
        DspEngineRegistry.clearTemporaryEqOverlay(deckRole)

    /** Physical-deck DJ EQ; independent of active/standby transition overlays. */
    fun setDjDeckEq(deckId: String, centersHz: DoubleArray, gainsDb: DoubleArray): Boolean =
        djDualDeckMode && DspEngineRegistry.setDjEqOverlay(deckId, centersHz, gainsDb)

    fun clearDjDeckEq(deckId: String): Boolean =
        DspEngineRegistry.clearDjEqOverlay(deckId)

    /** Independent per-deck low-pass/high-pass filter; type 0 bypasses. */
    fun setDjDeckFilter(deckId: String, type: Int, cutoffHz: Double): Boolean =
        djDualDeckMode && DspEngineRegistry.setDjDeckFilter(deckId, type, cutoffHz)

    /** Apply a real-time PCM effect to one identity-matched physical deck. */
    fun setAutomaticDjFx(
        deckId: String,
        expectedMediaId: String,
        mode: Int,
        wet: Float,
        feedback: Float,
        delayMs: Float,
        rateHz: Float,
    ): Boolean {
        if (deckId !in setOf("A", "B") || expectedMediaId.isBlank()) return false
        val player = playerForPhysicalDeck(deckId) ?: return false
        if (player.currentMediaItem?.mediaId != expectedMediaId || !player.isPlaying) return false
        return DspEngineSinkHook.setAutomaticFx(deckId, mode, wet, feedback, delayMs, rateHz)
    }

    /** Clear only the transient PCM effect; persistent deck EQ/filter state is untouched. */
    fun clearAutomaticDjFx(deckId: String, expectedMediaId: String): Boolean {
        if (deckId !in setOf("A", "B") || expectedMediaId.isBlank()) return false
        val player = playerForPhysicalDeck(deckId)
        // The outgoing player may already have been released by a completed
        // non-DJ crossfade. In that case the processor registry is gone too,
        // and DspEngineSinkHook treats the clear as an idempotent no-op.
        // If a player still owns this physical deck, never clear a replacement
        // media item using the previous transition's stale identity.
        if (player != null && player.currentMediaItem?.mediaId != expectedMediaId) return false
        return DspEngineSinkHook.clearAutomaticFx(deckId)
    }

    /** Pairwise RMS trim for one automatic DJ handoff; never changes manual channel gain. */
    fun setAutomaticDjPairGains(activeGain: Float, standbyGain: Float): Boolean {
        if (!djDualDeckMode || crossfadeStatus != "ready" ||
            !gainPolicy.setAutomaticDjPairGains(activeGain, standbyGain)
        ) return false
        applyDeckVolumes()
        return true
    }

    fun clearAutomaticDjPairGains(): Boolean {
        gainPolicy.clearAutomaticDjPairGains()
        if (::activePlayer.isInitialized) applyDeckVolumes()
        return true
    }

    fun setGainFactors(
        trackLevel: Float,
        preamp: Float,
        sleepFade: Float,
        focusDuck: Float,
    ): Boolean {
        if (!gainPolicy.setGainFactors(trackLevel, preamp, sleepFade, focusDuck)) return false
        applyDeckVolumes()
        return true
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audioManager.registerAudioDeviceCallback(scratchAudioDeviceCallback, mainHandler)
        }
        activePlayer = newPlayer(handleAudioFocus = media3AudioFocusEnabled, deckId = "A")
        activeDeckId = "A"
        DspEngineRegistry.setActiveDeck(activeDeckId)
        DspEngineSinkHook.activateDeck(activeDeckId)
        val releaseRenderer = DjScratchPcmReleaseRenderer(
            DjScratchPcmReleaseRenderer.AndroidTrackFactory(this),
        ) { scratchOutputRouteGeneration.snapshot() }
        val releaseCoordinator = DjScratchReleaseTransferCoordinator(
            djScratchReleaseOwnership,
            DjScratchPcmReleaseRendererAdapter(releaseRenderer),
        )
        djScratchReleaseLifecycle = DjScratchReleaseLifecycle(releaseCoordinator)
        djScratchReleaseScratchBuffer = ByteBuffer.allocateDirect(
            DjScratchReleaseTailBuffer.MAX_CAPACITY_FRAMES * 2 * Short.SIZE_BYTES,
        )
        // Media3 is the sole system-media publisher. Use Resonate's monochrome
        // status-bar mark; track artwork remains the large media-card artwork.
        setMediaNotificationProvider(
            DefaultMediaNotificationProvider.Builder(this).build().apply {
                setSmallIcon(R.drawable.ic_stat_resonate)
            },
        )
        mediaSession = MediaSession.Builder(this, activePlayer).build()
        applyMedia3FocusDisabled()
        applyDeckVolumes()
    }

    private fun newPlayer(handleAudioFocus: Boolean, deckId: String) = ExoPlayer.Builder(
        this,
        object : DefaultRenderersFactory(this) {
            override fun buildAudioSink(
                context: Context,
                enableFloatOutput: Boolean,
                enableAudioOutputPlaybackParams: Boolean,
            ): AudioSink {
                val timestampLedger = DjScratchTimestampLedger()
                val outputRoute = DjScratchAudioTrackRoute()
                val delegate = DefaultAudioSink.Builder(context)
                    .setAudioTrackProvider(outputRoute.audioTrackProvider)
                    .setAudioProcessors(
                        DspEngineSinkHook.createProcessors(
                            deckId,
                            timestampLedger,
                            djScratchMailboxes[deckId] ?: DjScratchControlMailbox(),
                        ),
                    )
                    // Media3 1.5.1 omits the user AudioProcessor chain when
                    // float output is selected. Resonate's native DSP and the
                    // timestamp/PCM history stages require the PCM16 processor path.
                    .setEnableFloatOutput(false)
                    .setEnableAudioTrackPlaybackParams(enableAudioOutputPlaybackParams)
                    .build()
                return TimestampedDjAudioSink(delegate, timestampLedger, outputRoute).also { timestampedSinksByDeck[deckId] = it }
            }
        },
    ).build().apply {
        val deck = this
        addAnalyticsListener(object : AnalyticsListener {
            override fun onAudioUnderrun(
                eventTime: AnalyticsListener.EventTime,
                bufferSize: Int,
                bufferSizeMs: Long,
                elapsedSinceLastFeedMs: Long,
            ) {
                synchronized(audioDiagnosticsLock) {
                    audioUnderrunCounts[deckId] = (audioUnderrunCounts[deckId] ?: 0) + 1
                    lastUnderrunDeck = deckId
                    lastUnderrunBufferSizeFrames = bufferSize.coerceAtLeast(0)
                    lastUnderrunBufferSizeMs = bufferSizeMs
                    lastUnderrunElapsedSinceFeedMs = elapsedSinceLastFeedMs
                    lastUnderrunElapsedRealtimeMs = android.os.SystemClock.elapsedRealtime()
                    val route = timestampedSinksByDeck[deckId]?.actualOutputRoute()
                    lastUnderrunContext = mapOf(
                        "mediaId" to deck.currentMediaItem?.mediaId,
                        "positionMs" to deck.currentPosition,
                        "bufferedPositionMs" to deck.bufferedPosition,
                        "playbackState" to deck.playbackState,
                        "isPlaying" to deck.isPlaying,
                        "playWhenReady" to deck.playWhenReady,
                        "playbackSpeed" to deck.playbackParameters.speed,
                        "audioSessionId" to deck.audioSessionId,
                        "routeDeviceId" to route?.routeDeviceId,
                        "routeSampleRate" to route?.sampleRate,
                        "routeChannelCount" to route?.channelCount,
                        "activeDeckIdAtEvent" to activeDeckId,
                        "isActiveDeck" to (deckId == activeDeckId),
                    )
                }
            }
        })
        setAudioAttributes(
            audioAttributes(),
            AudioOutputPolicy.handlesAudioFocus(
                isCanonicalActiveDeck = deckId == activeDeckId,
                focusHandlingEnabled = handleAudioFocus,
            ),
        )
        // Only the canonical active deck owns the noisy-output policy. The
        // standby deck must never independently react to a route change.
        setHandleAudioBecomingNoisy(
            AudioOutputPolicy.handlesBecomingNoisy(deckId == activeDeckId),
        )
        repeatMode = Player.REPEAT_MODE_OFF
        addListener(object : Player.Listener {
            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (handlingNativeFocusEvent ||
                    !::activePlayer.isInitialized || deck !== activePlayer
                ) return

                if (!playWhenReady) {
                    // MediaSession/headset/notification pause commands do not
                    // pass through Flutter. A real user pause cancels any
                    // pending post-interruption resume.
                    cancelPendingFocusResumeForUserIntent()
                    setAudioFocusHandling(false)
                    return
                }

                if (!nativeAudioFocusGranted) {
                    // External MediaSession play commands bypass the Flutter
                    // bridge. Stop the optimistic play request, acquire native
                    // focus, then restart only after Android grants it.
                    handlingNativeFocusEvent = true
                    try {
                        deck.pause()
                        cancelPendingFocusResumeForUserIntent()
                        if (setAudioFocusHandling(true) && !isCommunicationActive()) {
                            deck.play()
                        }
                    } finally {
                        handlingNativeFocusEvent = false
                    }
                }
            }

            override fun onPositionDiscontinuity(
                oldPosition: Player.PositionInfo,
                newPosition: Player.PositionInfo,
                reason: Int,
            ) {
                if (isDestroyed) return
                if (reason != Player.DISCONTINUITY_REASON_SEEK || !djDualDeckMode) return
                val physicalDeckId = when {
                    deck === activePlayer -> activeDeckId
                    deck === standbyPlayer -> standbyDeckId()
                    else -> null
                } ?: return
                djScratchMailboxes[physicalDeckId]?.snapshot()?.let { snapshot ->
                    djScratchMailboxes[physicalDeckId]?.clear(snapshot.mediaId)
                }
                val loop = djLoops[physicalDeckId] ?: return
                if (playerForPhysicalDeck(physicalDeckId) === deck &&
                    deck.currentMediaItem?.mediaId == loop.expectedMediaId
                ) {
                    armDjLoopBoundary(physicalDeckId, deck, loop, allowPastEnd = false)
                }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (isDestroyed) return
                // If the canonical DJ deck ends naturally while its physical
                // partner is already playing, hand MediaSession/focus ownership
                // to that audible deck. Do not do this for pause or buffering:
                // those states are handled by the operator/transport policies.
                if (djDualDeckMode && deck === activePlayer &&
                    playbackState == Player.STATE_ENDED
                ) {
                    val peerDeckId = standbyDeckId()
                    if (standbyPlayer?.isPlaying == true && !isCommunicationActive()) {
                        promoteDjCanonicalDeck(peerDeckId)
                        setAudioFocusHandling(true)
                    } else {
                        applyDeckVolumes()
                    }
                    return
                }
                // An incoming deck that reaches EOS during an audible fade
                // cannot be promoted. Invalidate the scheduled ramp immediately.
                if (deck === standbyPlayer &&
                    playbackState == Player.STATE_ENDED &&
                    crossfadeStatus in setOf("starting", "fading")
                ) {
                    abortIncomingCrossfade("incoming_ended_during_fade")
                    return
                }
                // The standby deck identity changes after promotion. Attach
                // readiness handling to both physical players so later preloads
                // receive the same deferred-start behavior.
                if (deck !== standbyPlayer ||
                    (crossfadeStatus != "preparing" && crossfadeStatus != "waiting_ready")
                ) return
                crossfadeStatus = when (playbackState) {
                    Player.STATE_READY -> "ready"
                    Player.STATE_IDLE, Player.STATE_BUFFERING -> "preparing"
                    Player.STATE_ENDED -> "incoming_ended"
                    else -> crossfadeStatus
                }
                if (playbackState == Player.STATE_READY ||
                    playbackState == Player.STATE_ENDED
                ) {
                    cancelStandbyPrepareTimeout()
                }
                if (playbackState == Player.STATE_READY) {
                    val pendingDuration = pendingCrossfadeDurationMs
                    if (pendingDuration != null && activePlayer.isPlaying) {
                        pendingCrossfadeDurationMs = null
                        beginCrossfade(pendingDuration)
                    } else {
                        // Keep the pending duration while the active deck is
                        // paused. Its isPlaying listener will resume the
                        // deferred start after focus/transport resumes.
                        crossfadeStatus = "ready"
                    }
                }
            }

            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                if (isDestroyed) return
                if (deck === standbyPlayer &&
                    crossfadeStatus in setOf(
                        "preparing", "waiting_ready", "ready", "starting", "fading",
                    )
                ) {
                    // Ignore late errors from a retired standby after promotion
                    // or cancellation; they no longer own the active transition.
                    abortIncomingCrossfade("incoming_player_error")
                }
            }

            override fun onMediaItemTransition(
                mediaItem: MediaItem?,
                reason: Int,
            ) {
                if (isDestroyed) return
                // Analysis hints are keyed to the physical A/B deck and exact
                // MediaItem identity. Queue changes and standby reuse invalidate
                // old track hints before the next PCM block can consume them.
                val physicalDeckId = when {
                    deck === activePlayer -> activeDeckId
                    deck === standbyPlayer -> standbyDeckId()
                    else -> null
                }
                lastMediaTransitionDeckId = physicalDeckId ?: deckId
                lastMediaTransitionMediaId = mediaItem?.mediaId
                lastMediaTransitionReason = reason
                lastMediaTransitionElapsedRealtimeMs = android.os.SystemClock.elapsedRealtime()
                if (physicalDeckId != null) {
                    invalidateScratchPcmWindow(physicalDeckId)
                    if (mediaItem != null) {
                        prefetchScratchPcmWindow(
                            physicalDeckId,
                            mediaItem,
                            deck.currentPosition.coerceAtLeast(0L) * 1_000L,
                        )
                    }
                    if (djScratchReleaseDeckId == physicalDeckId) abortDjScratchReleaseCapture()
                    // A MediaItem transition retires platter ownership even when
                    // the next queue occurrence has the same mediaId (Repeat One,
                    // duplicate playlist entries, or a repeated URI). Media ID alone
                    // is not an occurrence identity, so never carry scratch velocity
                    // or its PCM cursor across this boundary.
                    djScratchMailboxes[physicalDeckId]?.clear()
                    val loop = djLoops[physicalDeckId]
                    if (loop != null &&
                        (loop.remainingAutomaticRepeats != null ||
                            loop.expectedMediaId != mediaItem?.mediaId)
                    ) {
                        // Automatic loops are scoped to one queue occurrence,
                        // even when Repeat One reuses the same media ID.
                        clearDjDeckLoopInternal(physicalDeckId)
                    }
                    DspEngineRegistry.setDeckTrack(physicalDeckId, mediaItem?.mediaId)
                }
                // MediaSession controllers (headsets, Bluetooth, notification,
                // Android Auto) can navigate the active playlist without going
                // through the Flutter command lane. Invalidate any preloaded
                // incoming deck on those transitions so an old crossfade can
                // never promote stale queue content over the user's selection.
                if (deck === activePlayer) {
                    val preserveIncomingForFade = Media3PreloadInvalidationPolicy
                        .preserveIncomingOnAutomaticTransition(
                            crossfadeStatus = crossfadeStatus,
                            isAutomaticTransition = reason == Player.MEDIA_ITEM_TRANSITION_REASON_AUTO,
                        )
                    if (!preserveIncomingForFade) {
                        clearPreload("active_deck_media_item_transition")
                        stopTransitionPreview()
                    }
                }
            }

            override fun onPlaybackParametersChanged(playbackParameters: PlaybackParameters) {
                if (isDestroyed) return
                // The cursor rate is compensated against the playback speed
                // sampled when the platter command is published. Retire any
                // active command on a speed change; the next platter update
                // will be remapped against the new native speed readback.
                val physicalDeckId = when {
                    deck === activePlayer -> activeDeckId
                    deck === standbyPlayer -> standbyDeckId()
                    else -> null
                }
                if (physicalDeckId != null &&
                    djScratchMailboxes[physicalDeckId]?.snapshot()?.active == true
                ) {
                    djScratchMailboxes[physicalDeckId]?.clear()
                }
            }

            override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                if (isDestroyed) return
                // MediaSession/headset commands can bypass the Flutter bridge.
                // A canonical pause must also silence the separate DJ sample
                // player; otherwise it can remain audible under a paused track.
                if (
                    AudioOutputPolicy.shouldStopAuxiliaryAudio(
                        isCanonicalActiveDeck = deck === activePlayer,
                        playWhenReady = playWhenReady,
                    )
                ) {
                    stopAuxiliarySound()
                    stopVoiceCueSound()
                }
                // MediaSession commands (notification, headset, Android Auto)
                // bypass the Flutter bridge. A canonical pause must silence the
                // standby deck even when it is only preparing and no fade clock
                // is active.
                if (!playWhenReady) {
                    val physicalDeckId = when {
                        deck === activePlayer -> activeDeckId
                        deck === standbyPlayer -> standbyDeckId()
                        else -> null
                    }
                    if (physicalDeckId != null && djScratchReleaseDeckId == physicalDeckId) {
                        abortDjScratchReleaseCapture()
                    }
                }
                if (deck === activePlayer && !playWhenReady) {
                    val deckId = activeDeckId
                    val isIndependentDeckPause =
                        djDualDeckMode && suppressDjPeerPauseDeckId == deckId
                    djScratchMailboxes[deckId]?.clear()
                    if (isIndependentDeckPause) {
                        suppressDjPeerPauseDeckId = null
                    } else {
                        djScratchMailboxes[standbyDeckId()]?.clear()
                        standbyPlayer?.pause()
                    }
                    if (!djDualDeckMode) pauseCrossfade()
                    stopTransitionPreview()
                }
                // Never allow a deck to continue output in call/VoIP mode.
                if (playWhenReady && isCommunicationActive()) {
                    deck.pause()
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isDestroyed || !::activePlayer.isInitialized) return
                // In persistent DJ mode, either physical deck can start or
                // stop independently. Recompute physical A/B gains on both
                // callbacks so the surviving deck returns to unity when its
                // partner pauses, and the stored crossfader is restored when
                // the second deck becomes audible. A native transition owns
                // gain exclusively while starting/fading.
                if (djDualDeckMode) {
                    if (crossfadeStatus !in setOf("starting", "fading")) {
                        applyDeckVolumes()
                    }
                    if (isPlaying) {
                        val physicalDeckId = when {
                            deck === activePlayer -> activeDeckId
                            deck === standbyPlayer -> standbyDeckId()
                            else -> null
                        }
                        if (physicalDeckId != null) {
                            djLoops[physicalDeckId]?.let { loop ->
                                armDjLoopBoundary(physicalDeckId, deck, loop, allowPastEnd = true)
                            }
                        }
                    }
                    return
                }
                if (deck === standbyPlayer) {
                    // Do not attenuate the outgoing deck while ExoPlayer is
                    // still starting the incoming audio output. The fade clock
                    // begins only once the incoming deck is actually playing.
                    if (isPlaying && crossfadeStatus == "starting") {
                        val duration = startingCrossfadeDurationMs
                        if (duration != null && activePlayer.isPlaying) {
                            startCrossfadeRamp(duration, fadeGeneration)
                        }
                    } else if (crossfadeStatus == "fading" && isPlaying &&
                        crossfadeResumePending
                    ) {
                        // Resume the clock only when the incoming output is
                        // audible again; buffering after a pause cannot consume
                        // the remaining transition duration.
                        crossfadeResumePending = false
                        if (crossfadeClock.resume(android.os.SystemClock.elapsedRealtime())) {
                            fadeRunnable?.let(mainHandler::post)
                        }
                    } else if (crossfadeStatus == "fading" && !isPlaying &&
                        !crossfadeResumePending
                    ) {
                        // If only the incoming decoder buffers, freeze the
                        // envelope at its exact position until that output is
                        // audible again. The outgoing deck remains canonical.
                        recordCrossfadeInterruption("incoming_output_interrupted")
                        if (crossfadeClock.pause(android.os.SystemClock.elapsedRealtime())) {
                            crossfadeResumePending = true
                            fadeRunnable?.let(mainHandler::removeCallbacks)
                        }
                    }
                    return
                }
                if (deck !== activePlayer) return
                if (crossfadeStatus == "starting" && !isPlaying) {
                    // If playback is interrupted while the incoming output is
                    // starting, return to the deferred-ready state. Resume will
                    // retry without consuming any part of the fade duration.
                    pendingCrossfadeDurationMs = startingCrossfadeDurationMs
                    startingCrossfadeDurationMs = null
                    standbyPlayer?.pause()
                    DspEngineSinkHook.suspendDeck(standbyDeckId())
                    crossfadeStatus = "ready"
                    return
                }
                // A fade requested while the standby deck is preparing waits
                // for both decks to be runnable. Preserve that request across
                // transient focus/buffering pauses and start it on resume.
                if (crossfadeStatus == "waiting_ready" || crossfadeStatus == "ready") {
                    val pendingDuration = pendingCrossfadeDurationMs
                    if (isPlaying && pendingDuration != null &&
                        standbyPlayer?.playbackState == Player.STATE_READY
                    ) {
                        pendingCrossfadeDurationMs = null
                        beginCrossfade(pendingDuration)
                    }
                    return
                }
                if (crossfadeStatus != "fading") return
                // Freeze the native crossfade clock when the active deck
                // pauses, then resume the exact ramp position on playback.
                if (isPlaying) {
                    resumeCrossfade()
                } else {
                    pauseCrossfade()
                }
            }
        })
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? =
        mediaSession

    private fun audioAttributes() = AudioAttributes.Builder()
        .setUsage(C.USAGE_MEDIA)
        .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
        .build()

    /** Updates the gain law used by future and in-flight automatic crossfades. */
    fun setCrossfadeCurve(curve: String): Boolean {
        if (curve !in Media3CrossfadeEnvelope.supportedCurves) return false
        crossfadeCurve = curve
        return true
    }

    /** Prepares the inactive deck without disturbing current playback. */
    fun preloadNext(
        items: List<MediaItem>,
        startIndex: Int,
        startPositionMs: Long = 0L,
    ): Boolean {
        if (items.isEmpty() || startIndex !in items.indices || startPositionMs < 0L ||
            items.any { it.localConfiguration?.uri == null } || !::activePlayer.isInitialized
        ) return false
        stopTransitionPreview()
        cancelCrossfade()
        val standby = standbyPlayer ?: newPlayer(handleAudioFocus = false, deckId = standbyDeckId())
            .also { standbyPlayer = it }
        // cancelCrossfade may be completing a short outgoing-gain recovery
        // ramp. Preserve that live envelope when a rapid preload replaces standby.
        applyDeckVolumes()
        // Construct the second physical deck only when a preload is requested.
        // The full incoming queue and active transport parameters are copied
        // before preparation so promotion does not need to rebuild its playlist.
        standby.repeatMode = activePlayer.repeatMode
        standby.shuffleModeEnabled = activePlayer.shuffleModeEnabled
        standby.playbackParameters = activePlayer.playbackParameters
        standby.setMediaItems(items, startIndex, startPositionMs)
        standby.prepare()
        crossfadeStatus = "preparing"
        armStandbyPrepareTimeout(standby)
        return true
    }

    /**
     * Reconcile a live queue edit on the standby deck without discarding a
     * prepared incoming decoder. The current standby occurrence must remain at
     * the same index with the same media ID and URI; otherwise it is stale and
     * must be retired before it can be promoted.
     */
    fun synchronizePreload(items: List<MediaItem>): Boolean {
        val standby = standbyPlayer ?: return false
        val preparedIndex = standby.currentMediaItemIndex
        val preparedItem = standby.currentMediaItem ?: run {
            clearPreload("queue_sync_missing_prepared_item")
            return false
        }
        val preparedIdentity = Media3QueueEntryIdentity(
            mediaId = preparedItem.mediaId,
            uri = preparedItem.localConfiguration?.uri?.toString().orEmpty(),
        )
        val nextIdentity = items.map { item ->
            Media3QueueEntryIdentity(
                mediaId = item.mediaId,
                uri = item.localConfiguration?.uri?.toString().orEmpty(),
            )
        }
        if (!Media3QueueReconciliationPolicy.preservesPreparedOccurrence(
                newQueue = nextIdentity,
                preparedIndex = preparedIndex,
                preparedItem = preparedIdentity,
            )
        ) {
            clearPreload("queue_sync_prepared_occurrence_changed")
            return false
        }

        // Keep the prepared current MediaItem attached to the standby player.
        // Updating only the entries around it preserves its decoder, position,
        // and readiness while making the promoted deck's future queue canonical.
        standby.removeMediaItems(preparedIndex + 1, standby.mediaItemCount)
        standby.removeMediaItems(0, preparedIndex)
        if (preparedIndex > 0) {
            standby.addMediaItems(0, items.subList(0, preparedIndex))
        }
        if (preparedIndex < items.lastIndex) {
            standby.addMediaItems(preparedIndex + 1, items.subList(preparedIndex + 1, items.size))
        }
        return true
    }

    /**
     * Starts a cancellable gain ramp. Equal-power curves avoid the large perceived
     * dip of a linear crossfade. Calls are main-thread serialized by the bridge.
     */
    fun startCrossfade(durationMs: Long): Boolean {
        if (durationMs !in 250L..Int.MAX_VALUE.toLong()) return false
        val standby = standbyPlayer ?: run {
            crossfadeStatus = "incoming_not_ready"
            return false
        }
        if (standby.mediaItemCount == 0) {
            crossfadeStatus = "incoming_not_ready"
            return false
        }
        if (!activePlayer.isPlaying ||
            standby.playbackState != Player.STATE_READY
        ) {
            if (standby.playbackState != Player.STATE_READY &&
                standby.playbackState != Player.STATE_BUFFERING &&
                standby.playbackState != Player.STATE_IDLE
            ) {
                crossfadeStatus = "incoming_not_ready"
                return false
            }
            pendingCrossfadeDurationMs = durationMs
            crossfadeStatus = if (standby.playbackState == Player.STATE_READY) {
                "ready"
            } else {
                "waiting_ready"
            }
            return true
        }
        return beginCrossfade(durationMs)
    }

    /** Start the native selected-curve ramp only after standby is actually ready. */
    private fun beginCrossfade(durationMs: Long): Boolean {
        val standby = standbyPlayer ?: return false
        if (durationMs !in 250L..Int.MAX_VALUE.toLong() || !activePlayer.isPlaying ||
            standby.mediaItemCount == 0 ||
            standby.playbackState != Player.STATE_READY
        ) return false
        // A normal crossfade takes ownership of both decks. Abort any scratch
        // capture/held renderer before changing transition gains so a silenced
        // Media3 deck cannot be stranded behind an orphaned release AudioTrack.
        if (djScratchReleaseDeckId != null) abortDjScratchReleaseCapture()
        pendingCrossfadeDurationMs = null
        cancelCrossfade(
            clearOverlays = false,
            resetStandbySpeed = false,
            reason = "new_crossfade",
        )
        cancelCrossfadeGainRestore()
        gainPolicy.resetDecks()
        applyDeckVolumes()
        // Automatic loops yield immediately when a crossfade takes ownership.
        // Manual A/B loop state remains untouched.
        clearAutomaticDjLoopInternal(activeDeckId)
        // A crossfade owns both outputs; release active platters through
        // their short native fade before either deck enters the transition.
        for (deckId in listOf("A", "B")) {
            val player = playerForPhysicalDeck(deckId)
            val mediaId = player?.currentMediaItem?.mediaId
            val mailbox = djScratchMailboxes[deckId] ?: continue
            if (player != null && !mediaId.isNullOrBlank()) {
                mailbox.publish(
                    mediaId = mediaId,
                    active = false,
                    velocity = 1.0,
                    anchorMediaTimeUs = player.currentPosition.coerceAtLeast(0L) * 1_000L,
                )
            } else {
                mailbox.clear()
            }
        }
        val generation = ++fadeGeneration
        startingCrossfadeDurationMs = durationMs
        activeCrossfadeCurve = crossfadeCurve
        crossfadeStatus = "starting"
        gainPolicy.resetDecks()
        applyDeckVolumes()
        // The standby processor remains pass-through while merely preloaded.
        // Create/inherit its native DSP state only when it is about to join the fade.
        DspEngineSinkHook.activateDeck(standbyDeckId())
        standby.play()
        // isPlaying may already be true for an immediately-starting local
        // source. Handle that synchronously as well as through the listener.
        if (standby.isPlaying) {
            startCrossfadeRamp(durationMs, generation)
        }
        return true
    }

    /** Begin the gain ramp only after both decks are producing playback. */
    private fun startCrossfadeRamp(durationMs: Long, generation: Int) {
        if (generation != fadeGeneration || isDestroyed ||
            crossfadeStatus != "starting" || !activePlayer.isPlaying ||
            standbyPlayer?.isPlaying != true
        ) return
        startingCrossfadeDurationMs = null
        crossfadeClock.start(durationMs, android.os.SystemClock.elapsedRealtime())
        crossfadeResumePending = false
        crossfadeStatus = "fading"
        val task = object : Runnable {
            override fun run() {
                if (isDestroyed || !Media3CrossfadeEnvelope.shouldAdvanceRamp(
                        generationMatches = generation == fadeGeneration,
                        status = crossfadeStatus,
                    )
                ) return
                val progress = crossfadeClock.progress(android.os.SystemClock.elapsedRealtime())
                val (activeGain, standbyGain) = Media3CrossfadeEnvelope.gains(progress, activeCrossfadeCurve)
                gainPolicy.setCrossfadeGains(
                    active = activeGain,
                    standby = standbyGain,
                )
                applyDeckVolumes()
                if (progress >= 1f) {
                    val incomingPlayer = standbyPlayer ?: return
                    val oldPlayer = activePlayer
                    // The final envelope tick has already driven this output to
                    // zero through Media3GainPolicy. Keep the composed gain owner
                    // authoritative while swapping the canonical player reference.
                    val outgoingDeckId = activeDeckId
                    activePlayer = incomingPlayer
                    standbyPlayer = null
                    activeDeckId = if (activeDeckId == "A") "B" else "A"
                    DspEngineRegistry.setActiveDeck(activeDeckId)
                    DspEngineSinkHook.activateDeck(activeDeckId)
                    DspEngineSinkHook.suspendDeck(outgoingDeckId)
                    DspEngineRegistry.clearAllTemporaryEqOverlays()
                    activePlayer.setAudioAttributes(
                        audioAttributes(),
                        AudioOutputPolicy.handlesAudioFocus(
                            isCanonicalActiveDeck = true,
                            focusHandlingEnabled = media3AudioFocusEnabled,
                        ),
                    )
                    activePlayer.setHandleAudioBecomingNoisy(
                        AudioOutputPolicy.handlesBecomingNoisy(true),
                    )
                    // Rebind the canonical MediaSession before stopping the
                    // outgoing physical player. Its listener now observes it as
                    // standby, so the pause cannot be mistaken for a user pause
                    // of the newly promoted active deck.
                    mediaSession?.setPlayer(activePlayer)
                    // The old physical deck is no longer needed after promotion.
                    // Release it instead of keeping a second ExoPlayer alive.
                    oldPlayer.pause()
                    if (djDualDeckMode) {
                        // DJ mode keeps both physical ExoPlayers alive. The
                        // outgoing deck becomes the new standby instead of
                        // being destroyed after every handoff.
                        oldPlayer.setAudioAttributes(audioAttributes(), false)
                        oldPlayer.setHandleAudioBecomingNoisy(false)
                        standbyPlayer = oldPlayer
                        DspEngineSinkHook.suspendDeck(outgoingDeckId)
                    } else {
                        standbyPlayer = null
                        retireTimestampedSink(outgoingDeckId)
                        oldPlayer.release()
                        DspEngineSinkHook.forgetDeck(outgoingDeckId)
                    }
                    gainPolicy.resetDecks()
                    gainPolicy.clearAutomaticDjPairGains()
                    crossfadeStatus = "completed"
                    applyDeckVolumes()
                    fadeRunnable = null
                    crossfadeClock.reset()
                } else {
                    mainHandler.postDelayed(this, 32L)
                }
            }
        }
        fadeRunnable = task
        mainHandler.post(task)
    }

    /**
     * Freeze an in-flight transition when transport pauses. The active deck is
     * paused by the MediaSession command; this method freezes the ramp clock and
     * pauses the standby deck so neither audio nor fade progress advances silently.
     */
    fun pauseCrossfade(): Boolean {
        if (crossfadeStatus == "starting") {
            recordCrossfadeInterruption("transport_pause")
            pendingCrossfadeDurationMs = startingCrossfadeDurationMs
            startingCrossfadeDurationMs = null
            standbyPlayer?.pause()
            DspEngineSinkHook.suspendDeck(standbyDeckId())
            crossfadeStatus = "ready"
            return true
        }
        if (crossfadeStatus == "waiting_ready" || crossfadeStatus == "ready") {
            standbyPlayer?.pause()
            DspEngineSinkHook.suspendDeck(standbyDeckId())
            // Keep waiting_ready while preparation is incomplete. The standby
            // readiness listener must remain armed so it can finish the
            // deferred transition after a pause/resume cycle.
            return true
        }
        if (crossfadeStatus != "fading") return false
        recordCrossfadeInterruption("transport_pause")
        crossfadeResumePending = false
        if (!crossfadeClock.pause(android.os.SystemClock.elapsedRealtime())) return false
        fadeRunnable?.let(mainHandler::removeCallbacks)
        standbyPlayer?.pause()
        DspEngineSinkHook.suspendDeck(standbyDeckId())
        return true
    }

    /**
     * Hard silence barrier for a transport pause. Always pause both physical
     * decks, not just the deck participating in a currently-running fade.
     * This covers standby preparation and any stale standby playback state.
     */
    fun pauseAllDecks(): Boolean {
        if (!::activePlayer.isInitialized) return false
        clearAutomaticDjLoopInternal(activeDeckId)
        pauseCrossfade()
        activePlayer.pause()
        standbyPlayer?.pause()
        stopAuxiliarySound()
        stopTransitionPreview()
        return true
    }

    /** Resume both decks from the exact gain-ramp position at which they paused. */
    fun resumeCrossfade(): Boolean {
        val standby = standbyPlayer ?: return false
        if (crossfadeStatus != "fading" || fadeRunnable == null) return false
        DspEngineSinkHook.activateDeck(standbyDeckId())
        crossfadeResumePending = true
        standby.play()
        // Local sources may resume synchronously. Otherwise the standby
        // isPlaying listener resumes the clock when audio output is ready.
        if (standby.isPlaying && crossfadeResumePending) {
            crossfadeResumePending = false
            if (crossfadeClock.resume(android.os.SystemClock.elapsedRealtime())) {
                mainHandler.post(fadeRunnable!!)
            }
        }
        return true
    }

    /**
     * Navigate the currently promoted physical deck as one main-thread operation.
     * Clearing standby before dispatch prevents a prepared/fading deck from
     * continuing to output while the active queue advances. Using activePlayer
     * (rather than a previously captured deck reference) also makes the command
     * promotion-safe after MediaSession.setPlayer() swaps the canonical deck.
     */
    fun skipToNext(): Boolean {
        if (!::activePlayer.isInitialized) return false
        clearPreload("skip_to_next")
        activePlayer.seekToNextMediaItem()
        return true
    }

    /** Same promotion-safe transport barrier as [skipToNext]. */
    fun skipToPrevious(): Boolean {
        if (!::activePlayer.isInitialized) return false
        clearPreload("skip_to_previous")
        activePlayer.seekToPreviousMediaItem()
        return true
    }

    /**
     * Invalidates the standby deck when the active source or queue is replaced.
     * Without this, a later crossfade could promote a track from an obsolete queue.
     */
    private var lastPreloadInvalidationReason: String? = null
    private var lastPreloadInvalidationElapsedRealtimeMs: Long? = null
    private var preloadInvalidationCount: Long = 0

    fun clearPreload(reason: String = "unspecified"): Boolean {
        if (!::activePlayer.isInitialized) return false
        lastPreloadInvalidationReason = reason
        lastPreloadInvalidationElapsedRealtimeMs = android.os.SystemClock.elapsedRealtime()
        preloadInvalidationCount++
        pendingCrossfadeDurationMs = null
        cancelCrossfade(reason = reason)
        val standby = standbyPlayer
        if (standby != null) {
            val retiringDeckId = standbyDeckId()
            DspEngineRegistry.setDeckTrack(retiringDeckId, null)
            standby.pause()
            standby.clearMediaItems()
            if (djDualDeckMode) {
                // Preserve the physical player and DSP attachment for the
                // next independently prepared DJ deck occurrence.
                DspEngineSinkHook.suspendDeck(retiringDeckId)
            } else {
                standbyPlayer = null
                DspEngineSinkHook.suspendDeck(retiringDeckId)
                DspEngineSinkHook.forgetDeck(retiringDeckId)
                retireTimestampedSink(retiringDeckId)
                standby.release()
            }
        }
        crossfadeStatus = "idle"
        if (djDualDeckMode) applyDeckVolumes()
        return true
    }

    /**
     * A crossfade may promote physical deck B. A fresh user-selected queue is
     * ordinary playback, so return ownership to a newly-created primary A deck
     * rather than letting B become the long-lived default player.
     */
    fun restorePrimaryDeckForNewSelection(): Boolean {
        if (!::activePlayer.isInitialized) return false
        // Player selection can bypass the explicit DJ-mode exit action. Clear
        // all DJ-only processing before either physical deck returns to the
        // ordinary Player lifecycle.
        if (!DspEngineRegistry.clearDjEqOverlay("A") ||
            !DspEngineRegistry.clearDjEqOverlay("B") ||
            !DspEngineRegistry.clearDjDeckFilter("A") ||
            !DspEngineRegistry.clearDjDeckFilter("B")) return false
        // A new Player selection exits DJ's persistent pair and restores the
        // ordinary single-user-deck lifecycle before loading its queue.
        clearPreload("restore_primary_deck_for_new_selection")
        stopTransitionPreview()
        abortDjScratchReleaseCapture()
        djScratchMailboxes.values.forEach { it.clear() }
        clearDjDeckLoopInternal("A")
        clearDjDeckLoopInternal("B")
        djDualDeckMode = false
        if (activeDeckId == "A") {
            // clearPreload preserves the standby player while DJ mode is active.
            // A direct selection can therefore leave physical B alive even though
            // A is already canonical; retire that deck explicitly on this branch.
            val retiredStandby = standbyPlayer
            standbyPlayer = null
            retiredStandby?.let { retired ->
                retired.pause()
                retireTimestampedSink("B")
                retired.release()
            }
            DspEngineRegistry.setDeckTrack("B", null)
            invalidateScratchPcmWindow("B")
            DspEngineSinkHook.suspendDeck("B")
            DspEngineSinkHook.forgetDeck("B")
            DspEngineRegistry.setActiveDeck("A")
            DspEngineSinkHook.activateDeck("A")
            gainPolicy.resetDecks()
            applyDeckVolumes()
            crossfadeStatus = "idle"
            return true
        }

        val outgoing = activePlayer
        // After a DJ promotion, standbyPlayer is the retired physical A player.
        // Release it before constructing the replacement A player: both players
        // cannot safely own the same deck's DSP sink/AudioTrack registration.
        val retiredPrimary = standbyPlayer
        standbyPlayer = null
        retiredPrimary?.let { retired ->
            retired.pause()
            retireTimestampedSink("A")
            retired.release()
        }
        DspEngineRegistry.setDeckTrack("A", null)
        DspEngineRegistry.setDeckTrack("B", null)
        invalidateScratchPcmWindow("A")
        invalidateScratchPcmWindow("B")
        DspEngineSinkHook.suspendDeck("A")
        DspEngineSinkHook.forgetDeck("A")
        val primary = newPlayer(
            handleAudioFocus = media3AudioFocusEnabled,
            deckId = "A",
        )
        primary.repeatMode = outgoing.repeatMode
        primary.shuffleModeEnabled = outgoing.shuffleModeEnabled
        primary.playbackParameters = outgoing.playbackParameters

        // Rebind the canonical session before retiring B. The caller will load
        // the newly selected queue into this clean A deck immediately afterward.
        activePlayer = primary
        activeDeckId = "A"
        // The player was constructed while B was still canonical, so its
        // initial audio attributes deliberately disabled focus/noisy handling.
        // Rebind those policies after the canonical role has moved to A.
        primary.setAudioAttributes(
            audioAttributes(),
            AudioOutputPolicy.handlesAudioFocus(
                isCanonicalActiveDeck = true,
                focusHandlingEnabled = media3AudioFocusEnabled,
            ),
        )
        primary.setHandleAudioBecomingNoisy(AudioOutputPolicy.handlesBecomingNoisy(true))
        DspEngineRegistry.setActiveDeck("A")
        DspEngineSinkHook.activateDeck("A")
        mediaSession?.setPlayer(primary)

        outgoing.pause()
        retireTimestampedSink("B")
        outgoing.release()
        DspEngineSinkHook.suspendDeck("B")
        DspEngineSinkHook.forgetDeck("B")
        gainPolicy.resetDecks()
        applyDeckVolumes()
        crossfadeStatus = "idle"
        return true
    }

    /** Atomically restore primary A and load a fresh user-selected queue. */
    fun seekTo(positionMs: Long): Boolean? {
        if (!::activePlayer.isInitialized || isDestroyed) return null
        val player = activePlayer
        val targetPositionMs = Media3SeekPolicy.resolve(
            requestedPositionMs = positionMs,
            durationMs = player.duration.takeIf { it != C.TIME_UNSET },
            isSeekable = player.isCurrentMediaItemSeekable,
        ) ?: return false
        return try {
            player.seekTo(targetPositionMs)
            // Retire an A/B loop only after the native player accepted the seek.
            // A rejected seek must not silently change the operator's loop state.
            val activeLoop = djLoops[activeDeckId]
            if (activeLoop?.remainingAutomaticRepeats != null ||
                (djDualDeckMode && activeLoop != null &&
                    (targetPositionMs < activeLoop.range.startMs || targetPositionMs >= activeLoop.range.endMs))
            ) {
                clearDjDeckLoopInternal(activeDeckId)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * Cue the prepared incoming deck without touching canonical transport.
     * Only an idle, ready standby occurrence may be repositioned; the media ID
     * is supplied by the caller to fail closed if the preload was replaced.
     */
    fun seekStandby(
        positionMs: Long,
        expectedMediaId: String,
        expectedQueueIndex: Int,
    ): Boolean {
        if (!::activePlayer.isInitialized || positionMs < 0L || expectedQueueIndex < 0 ||
            expectedMediaId.isBlank() || crossfadeStatus != "ready" ||
            pendingCrossfadeDurationMs != null || startingCrossfadeDurationMs != null
        ) return false
        val standby = standbyPlayer ?: return false
        if (standby.isPlaying || standby.playbackState != Player.STATE_READY ||
            standby.currentMediaItemIndex != expectedQueueIndex ||
            standby.currentMediaItem?.mediaId != expectedMediaId
        ) return false
        val duration = standby.duration
        if (duration != C.TIME_UNSET && positionMs > duration) return false
        return try {
            standby.seekTo(positionMs)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun loadNewQueue(items: List<MediaItem>, startIndex: Int): Boolean {
        if (items.isEmpty() || startIndex !in items.indices ||
            items.any { it.localConfiguration?.uri == null } ||
            !restorePrimaryDeckForNewSelection()
        ) return false
        activePlayer.setMediaItems(items, startIndex, 0L)
        activePlayer.prepare()
        return true
    }

    private fun recordCrossfadeInterruption(reason: String, progress: Float? = null) {
        val now = android.os.SystemClock.elapsedRealtime()
        lastCrossfadeInterruptionReason = reason
        lastCrossfadeInterruptionProgress = progress ?: if (crossfadeStatus == "fading") {
            crossfadeClock.progress(now)
        } else {
            0f
        }
        lastCrossfadeInterruptionElapsedRealtimeMs = now
        lastCrossfadeInterruptionActivePositionMs =
            if (::activePlayer.isInitialized) activePlayer.currentPosition.coerceAtLeast(0L) else 0L
        lastCrossfadeInterruptionIncomingPositionMs =
            standbyPlayer?.currentPosition?.coerceAtLeast(0L) ?: 0L
    }

    private fun cancelCrossfadeGainRestore() {
        cancelRestoreGeneration++
        cancelRestoreRunnable?.let(mainHandler::removeCallbacks)
        cancelRestoreRunnable = null
    }

    private fun restoreOutgoingGainAfterCancellation(
        startProgress: Float,
        expectedPlayer: ExoPlayer,
        expectedDeckId: String,
    ) {
        cancelCrossfadeGainRestore()
        val generation = cancelRestoreGeneration
        val startedAt = android.os.SystemClock.elapsedRealtime()
        val durationMs = 72L
        val task = object : Runnable {
            override fun run() {
                if (generation != cancelRestoreGeneration || isDestroyed) return
                // Never apply an old deck's recovery gain to a newly promoted
                // or newly selected canonical player.
                val ownsCanonicalDeck =
                    activePlayer === expectedPlayer && activeDeckId == expectedDeckId
                if (!Media3CrossfadeEnvelope.shouldRestoreCancelledGain(
                        generationMatches = generation == cancelRestoreGeneration,
                        canonicalDeckMatches = ownsCanonicalDeck,
                    )
                ) {
                    if (generation == cancelRestoreGeneration) {
                        cancelCrossfadeGainRestore()
                        gainPolicy.resetDecks()
                        applyDeckVolumes()
                    }
                    return
                }
                val elapsed = (android.os.SystemClock.elapsedRealtime() - startedAt)
                    .coerceAtLeast(0L)
                val fraction = (elapsed.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f)
                val progress = Media3CrossfadeEnvelope.restorationProgress(
                    startProgress = startProgress,
                    elapsedFraction = fraction,
                )
                val (activeGain, _) = Media3CrossfadeEnvelope.gains(progress)
                gainPolicy.setCrossfadeGains(active = activeGain, standby = 0f)
                applyDeckVolumes()
                if (fraction >= 1f) {
                    cancelRestoreRunnable = null
                    gainPolicy.resetDecks()
                    applyDeckVolumes()
                } else {
                    mainHandler.postDelayed(this, 16L)
                }
            }
        }
        cancelRestoreRunnable = task
        mainHandler.post(task)
    }

    private fun abortIncomingCrossfade(reason: String) {
        cancelCrossfade(reason = reason)
        // Keep the terminal failure visible to the provider recovery loop.
        crossfadeStatus = "incoming_error"
    }

    fun cancelCrossfade(
        clearOverlays: Boolean = true,
        resetStandbySpeed: Boolean = true,
        reason: String = "explicit_cancel",
    ): Boolean {
        val wasAudibleFade = crossfadeStatus == "fading"
        crossfadeResumePending = false
        cancelStandbyPrepareTimeout()
        val interruptedProgress = if (wasAudibleFade) {
            crossfadeClock.progress(android.os.SystemClock.elapsedRealtime())
        } else {
            0f
        }
        val restorePlayer = if (wasAudibleFade) activePlayer else null
        val restoreDeckId = if (restorePlayer != null) activeDeckId else null
        if (wasAudibleFade) recordCrossfadeInterruption(reason, interruptedProgress)
        // beginCrossfade calls cancelCrossfade("new_crossfade") internally;
        // preserve the freshly-installed pair trim through that handoff.
        if (reason != "new_crossfade") gainPolicy.clearAutomaticDjPairGains()
        stopTransitionPreview()
        pendingCrossfadeDurationMs = null
        startingCrossfadeDurationMs = null
        fadeGeneration++
        if (clearOverlays) DspEngineRegistry.clearAllTemporaryEqOverlays()
        fadeRunnable?.let(mainHandler::removeCallbacks)
        fadeRunnable = null
        crossfadeClock.reset()
        if (::activePlayer.isInitialized) {
            // Silence the incoming output first. During an audible fade, retain
            // the exact outgoing gain and restore it smoothly instead of jumping.
            standbyPlayer?.let {
                it.pause()
                DspEngineSinkHook.suspendDeck(standbyDeckId())
                if (resetStandbySpeed) it.playbackParameters = activePlayer.playbackParameters
            }
        }
        if (crossfadeStatus == "fading" || crossfadeStatus == "starting" ||
            crossfadeStatus == "preparing" || crossfadeStatus == "waiting_ready" ||
            crossfadeStatus == "ready"
        ) {
            crossfadeStatus = "cancelled"
        }
        if (::activePlayer.isInitialized) {
            if (wasAudibleFade && restorePlayer != null && restoreDeckId != null) {
                val (outgoingGain, _) = Media3CrossfadeEnvelope.gains(interruptedProgress)
                gainPolicy.setCrossfadeGains(active = outgoingGain, standby = 0f)
                restoreOutgoingGainAfterCancellation(
                    startProgress = interruptedProgress,
                    expectedPlayer = restorePlayer,
                    expectedDeckId = restoreDeckId,
                )
                // The restore runnable now owns gain composition, including
                // persistent A/B mode, until the canonical deck is back at unity.
                applyDeckVolumes()
            } else if (cancelRestoreRunnable == null) {
                gainPolicy.resetDecks()
                applyDeckVolumes()
            }
        }
        return true
    }

    fun crossfadeState(): Map<String, Any?> = mapOf(
        "status" to crossfadeStatus,
        "generation" to fadeGeneration,
        "lastInterruptionReason" to lastCrossfadeInterruptionReason,
        "lastInterruptionProgress" to lastCrossfadeInterruptionProgress,
        "lastInterruptionElapsedRealtimeMs" to lastCrossfadeInterruptionElapsedRealtimeMs,
        "lastInterruptionActivePositionMs" to lastCrossfadeInterruptionActivePositionMs,
        "lastInterruptionIncomingPositionMs" to lastCrossfadeInterruptionIncomingPositionMs,
        "gainRestoreInProgress" to (cancelRestoreRunnable != null),
        "resumePending" to crossfadeResumePending,
        "progress" to when (crossfadeStatus) {
            "fading" -> crossfadeClock.progress(android.os.SystemClock.elapsedRealtime())
            "completed" -> 1f
            else -> 0f
        },
        "activeDeckId" to activeDeckId,
        "djDualDeckMode" to djDualDeckMode,
        "djCrossfaderPosition" to djCrossfaderPosition,
        "djDeckGainA" to djDeckGainA,
        "djDeckGainB" to djDeckGainB,
        "deckA" to physicalDeckState("A"),
        "deckB" to physicalDeckState("B"),
        "activeMediaId" to activePlayer.currentMediaItem?.mediaId,
        "incomingReady" to (standbyPlayer?.playbackState == Player.STATE_READY),
        "incomingMediaId" to standbyPlayer?.currentMediaItem?.mediaId,
        "activePositionMs" to activePlayer.currentPosition.coerceAtLeast(0L),
        "incomingPositionMs" to (standbyPlayer?.currentPosition?.coerceAtLeast(0L) ?: 0L),
        "activeVolume" to activePlayer.volume,
        "incomingVolume" to (standbyPlayer?.volume ?: 0f),
        "activeSpeed" to activePlayer.playbackParameters.speed,
        "activePitch" to activePlayer.playbackParameters.pitch,
        "standbySpeed" to standbyPlayer?.playbackParameters?.speed,
        "standbyPitch" to standbyPlayer?.playbackParameters?.pitch,
        "lastMediaTransitionDeckId" to lastMediaTransitionDeckId,
        "lastMediaTransitionMediaId" to lastMediaTransitionMediaId,
        "lastMediaTransitionReason" to lastMediaTransitionReason,
        "lastMediaTransitionReasonName" to when (lastMediaTransitionReason) {
            Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT -> "repeat"
            Player.MEDIA_ITEM_TRANSITION_REASON_AUTO -> "auto"
            Player.MEDIA_ITEM_TRANSITION_REASON_SEEK -> "seek"
            Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED -> "playlist_changed"
            else -> "unknown"
        },
        "lastMediaTransitionElapsedRealtimeMs" to lastMediaTransitionElapsedRealtimeMs,
        "lastPreloadInvalidationReason" to lastPreloadInvalidationReason,
        "lastPreloadInvalidationElapsedRealtimeMs" to lastPreloadInvalidationElapsedRealtimeMs,
        "preloadInvalidationCount" to preloadInvalidationCount,
    )

    private fun physicalDeckState(deckId: String): Map<String, Any?>? {
        val player = when {
            activeDeckId == deckId -> activePlayer
            standbyDeckId() == deckId -> standbyPlayer
            else -> null
        } ?: return null
        return mapOf(
            "deckId" to deckId,
            "mediaId" to player.currentMediaItem?.mediaId,
            "uri" to player.currentMediaItem?.localConfiguration?.uri?.toString(),
            "title" to player.mediaMetadata.title?.toString(),
            "artist" to player.mediaMetadata.artist?.toString(),
            "album" to player.mediaMetadata.albumTitle?.toString(),
            "positionMs" to player.currentPosition.coerceAtLeast(0L),
            "bufferedPositionMs" to player.bufferedPosition.coerceAtLeast(0L),
            "durationMs" to player.duration.takeIf { it != C.TIME_UNSET }?.coerceAtLeast(0L),
            "isPlaying" to player.isPlaying,
            "playWhenReady" to player.playWhenReady,
            "playbackState" to player.playbackState,
            "mediaItemIndex" to player.currentMediaItemIndex,
            "mediaItemCount" to player.mediaItemCount,
            "volume" to player.volume,
            "channelGain" to if (deckId == "A") djDeckGainA else djDeckGainB,
            "speed" to player.playbackParameters.speed,
            "pitch" to player.playbackParameters.pitch,
            "audioSessionId" to player.audioSessionId,
            "loopActive" to (djLoops[deckId] != null),
            "loopStartMs" to djLoops[deckId]?.range?.startMs,
            "loopEndMs" to djLoops[deckId]?.range?.endMs,
        )
    }

    private var isDestroyed = false

    override fun onDestroy() {
        isDestroyed = true
        cancelCrossfade(reason = "service_destroyed")
        cancelCrossfadeGainRestore()
        abortDjScratchReleaseCapture()
        djLoops.values.forEach { loop ->
            loop.triggerMessage?.cancel()
            loop.boundaryMessage?.cancel()
        }
        djLoops.clear()
        djScratchMailboxes.values.forEach { it.clear() }
        mainHandler.removeCallbacksAndMessages(null)
        cancelPendingFocusResumeForUserIntent()
        setAudioFocusHandling(false)
        // Clear process-local DJ EQ/filter state even if teardown bypassed the
        // normal mode-exit command. This prevents stale overlays from leaking
        // into the next Media3 service instance or ordinary Player session.
        DspEngineRegistry.resetDjDeckOverlaysForServiceTeardown()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            audioManager.unregisterAudioDeviceCallback(scratchAudioDeviceCallback)
        }
        // Permanently retire each deck wrapper before releasing its player.
        // Clearing the map alone would leave wrappers active inside Media3 and
        // allow late callbacks to query a released AudioTrack.
        retireTimestampedSink("A")
        retireTimestampedSink("B")
        // Do not instantiate the lazy scratch sources merely to tear them down.
        // A service that never used platter PCM should not register fresh DSP
        // sources while destruction is already in progress.
        if (scratchWindowSourcesDelegate.isInitialized()) {
            scratchWindowSources.values.forEach { it.close() }
        }
        scratchWindowUris.clear()
        scratchWindowTrackKeys.clear()
        scratchWindowExecutor.shutdownNow()
        mediaSession?.release()
        mediaSession = null
        // Preview shutdown restores the canonical gain envelope. Do it while
        // the canonical player is still alive; late callbacks are fenced above.
        stopTransitionPreview()
        DspEngineSinkHook.suspendDeck("A")
        DspEngineSinkHook.suspendDeck("B")
        // Service destruction is the final ownership boundary for both
        // physical Media3 decks. Retire their timestamp wrappers before
        // releasing either player so late renderer callbacks cannot keep
        // reading stale AudioTrack clocks or route snapshots.
        retireTimestampedSink("A")
        retireTimestampedSink("B")
        if (::activePlayer.isInitialized) activePlayer.release()
        standbyPlayer?.release()
        standbyPlayer = null
        DspEngineSinkHook.forgetDeck("A")
        DspEngineSinkHook.forgetDeck("B")
        auxiliaryPlayer?.release()
        auxiliaryPlayer = null
        voiceCuePlayer?.release()
        voiceCuePlayer = null
        previewOutgoingPlayer?.release()
        previewIncomingPlayer?.release()
        previewSfxPlayer?.release()
        previewOutgoingPlayer = null
        previewIncomingPlayer = null
        previewSfxPlayer = null
        DspEngineSinkHook.forgetDeck("preview_out")
        DspEngineSinkHook.forgetDeck("preview_in")
        // abortDjScratchReleaseCapture has already interrupted the worker and
        // queued renderer ownership cleanup; graceful shutdown lets that cleanup
        // run after the current bounded transfer unwinds.
        scratchReleaseExecutor.shutdown()
        if (instance === this) instance = null
        super.onDestroy()
    }

    companion object {
        private const val STANDBY_PREPARE_TIMEOUT_MS = 15_000L

        @Volatile
        var instance: Media3PlaybackService? = null
            private set
    }
}