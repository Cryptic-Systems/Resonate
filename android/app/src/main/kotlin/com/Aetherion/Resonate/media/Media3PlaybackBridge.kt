package com.Aetherion.Resonate.media

import android.content.ComponentName
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executor

/**
 * Narrow Flutter boundary for the isolated Media3 prototype.
 *
 * Native Media3 objects stay native; Flutter receives commands and immutable
 * state snapshots rather than mutable player objects.
 */
class Media3PlaybackBridge(
    context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    // The bridge can outlive an Activity across configuration changes while its
    // FlutterEngine and BinaryMessenger remain attached. Never retain the
    // Activity instance through the MediaController connection.
    private val applicationContext = context.applicationContext

    companion object {
        private const val POSITION_UPDATE_INTERVAL_MS = 250L
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { command -> mainHandler.post(command) }
    private val methodChannel = MethodChannel(messenger, "com.aetherion.resonate/media3")
    private val eventChannel = EventChannel(messenger, "com.aetherion.resonate/media3_events")
    private var eventSink: EventChannel.EventSink? = null
    private var eventStreamGeneration = 0L
    private var controller: MediaController? = null
    private var controllerFuture: ListenableFuture<MediaController>? = null
    private var released = false

    private val positionTicker = object : Runnable {
        override fun run() {
            if (released || eventSink == null || controller == null) {
                return
            }
            // Keep publishing snapshots while paused as well as while playing.
            // MediaSession.setPlayer() can swap the physical deck at a crossfade
            // boundary without a reliable isPlaying edge reaching this bridge.
            // A continuously refreshed snapshot prevents Flutter's play state,
            // current item and seek bar from remaining bound to the outgoing deck.
            publishState()
            mainHandler.postDelayed(this, POSITION_UPDATE_INTERVAL_MS)
        }
    }

    // Monotonic controller event revision lets queue replacement wait until
    // MediaSession.setPlayer() has rebound the controller to the new canonical
    // physical deck. A command must not race ahead and target the retired deck.
    private var playerEventRevision = 0L
    // Invalidates delayed acknowledgements when a newer queue mutation supersedes them.
    private var queueLoadGeneration = 0L
    private val listener = object : Player.Listener {
        override fun onEvents(player: Player, events: Player.Events) {
            playerEventRevision++
            publishState()
            schedulePositionUpdates()
        }
    }

    private fun acknowledgeQueueLoad(
        connected: MediaController,
        expectedItem: MediaItem,
        expectedIndex: Int,
        initialRevision: Long,
        generation: Long,
        attempt: Int,
        result: MethodChannel.Result,
    ) {
        if (released) {
            result.error("MEDIA3_BRIDGE_RELEASED", "Playback bridge was released during queue selection.", null)
            return
        }
        if (generation != queueLoadGeneration) {
            result.error(
                "MEDIA3_QUEUE_LOAD_SUPERSEDED",
                "A newer queue operation replaced this selection before it was acknowledged.",
                null,
            )
            return
        }
        val current = connected.currentMediaItem
        val acknowledged = Media3QueueLoadAcknowledgementPolicy.isAcknowledged(
            initialEventRevision = initialRevision,
            currentEventRevision = playerEventRevision,
            currentMediaId = current?.mediaId,
            expectedMediaId = expectedItem.mediaId,
            currentUri = current?.localConfiguration?.uri?.toString(),
            expectedUri = expectedItem.localConfiguration?.uri?.toString(),
            currentIndex = connected.currentMediaItemIndex,
            expectedIndex = expectedIndex,
        )
        if (acknowledged) {
            result.success(true)
            return
        }
        if (attempt >= 48) {
            result.error(
                "MEDIA3_QUEUE_BIND_TIMEOUT",
                "The native playback session did not acknowledge the selected track on its canonical deck.",
                mapOf(
                    "expectedMediaId" to expectedItem.mediaId,
                    "expectedIndex" to expectedIndex,
                    "observedMediaId" to current?.mediaId,
                    "observedIndex" to connected.currentMediaItemIndex,
                    "eventRevision" to playerEventRevision,
                    "initialRevision" to initialRevision,
                ),
            )
            return
        }
        mainHandler.postDelayed({
            acknowledgeQueueLoad(
                connected,
                expectedItem,
                expectedIndex,
                initialRevision,
                generation,
                attempt + 1,
                result,
            )
        }, 50L)
    }

    private fun schedulePositionUpdates() {
        stopPositionUpdates()
        if (!released && eventSink != null && controller != null) {
            mainHandler.postDelayed(positionTicker, POSITION_UPDATE_INTERVAL_MS)
        }
    }

    private fun stopPositionUpdates() {
        mainHandler.removeCallbacks(positionTicker)
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        ensureConnected { connected ->
            if (connected == null) {
                result.error("MEDIA3_NOT_READY", "Could not connect to the native Media3 session.", null)
            } else {
                executeCommand(call, connected, result)
            }
        }
    }

    private fun executeCommand(
        call: MethodCall,
        connected: MediaController,
        result: MethodChannel.Result,
    ) {
        try {
            when (call.method) {
                "setQueue" -> {
                    val rawItems = call.argument<List<Map<String, Any?>>>("items")
                    val startIndex = call.argument<Number>("startIndex")?.toInt() ?: 0
                    if (rawItems.isNullOrEmpty()) {
                        result.error("INVALID_QUEUE", "At least one playable queue item is required.", null)
                        return
                    }
                    if (startIndex !in rawItems.indices) {
                        result.error("INVALID_QUEUE_INDEX", "startIndex must identify an item in the queue.", null)
                        return
                    }
                    val items = mutableListOf<MediaItem>()
                    for (raw in rawItems) {
                        val source = raw["uri"] as? String
                        if (source.isNullOrBlank()) {
                            result.error("INVALID_QUEUE", "Every queue item needs a non-empty URI.", null)
                            return
                        }
                        val uri = Uri.parse(source)
                        val title = (raw["title"] as? String)?.takeIf { it.isNotBlank() }
                            ?: uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
                            ?: "Unknown track"
                        val metadata = MediaMetadata.Builder()
                            .setTitle(title)
                            .setArtist(raw["artist"] as? String)
                            .setAlbumTitle(raw["album"] as? String)
                            .apply {
                                val artwork = raw["artworkUri"] as? String
                                if (!artwork.isNullOrBlank()) setArtworkUri(Uri.parse(artwork))
                            }
                            .build()
                        items += MediaItem.Builder()
                            .setMediaId((raw["id"] as? String)?.takeIf { it.isNotBlank() } ?: source)
                            .setUri(uri)
                            .setMediaMetadata(metadata)
                            .build()
                    }
                    // Route fresh user selections through the service's current
                    // physical activePlayer. This avoids issuing setMediaItems via a
                    // MediaController that may still be resolving the just-swapped B
                    // player while the MediaSession is being rebound to primary A.
                    // Do not acknowledge loadQueue until the controller emits a new
                    // player event and reports this exact occurrence. MusicProvider
                    // sends seek/play immediately after this future completes.
                    val generation = ++queueLoadGeneration
                    val initialRevision = playerEventRevision
                    val selectedItem = items[startIndex]
                    val service = Media3PlaybackService.instance
                    val loaded = if (service != null) {
                        service.loadNewQueue(items, startIndex)
                    } else {
                        connected.setMediaItems(items, startIndex, 0L)
                        connected.prepare()
                        true
                    }
                    if (!loaded) {
                        result.error(
                            "MEDIA3_QUEUE_LOAD_FAILED",
                            "The selected queue could not be loaded into the primary playback deck.",
                            null,
                        )
                        return
                    }
                    acknowledgeQueueLoad(
                        connected,
                        selectedItem,
                        startIndex,
                        initialRevision,
                        generation,
                        0,
                        result,
                    )
                }
                "synchronizeQueue" -> {
                    ++queueLoadGeneration
                    val rawItems = call.argument<List<Map<String, Any?>>>("items")
                    if (rawItems.isNullOrEmpty()) {
                        Media3PlaybackService.instance?.clearPreload("bridge_synchronize_queue_empty")
                        connected.stop()
                        connected.clearMediaItems()
                        result.success(true)
                        return
                    }
                    val items = mutableListOf<MediaItem>()
                    for (raw in rawItems) {
                        val source = raw["uri"] as? String
                        if (source.isNullOrBlank()) {
                            result.error("INVALID_QUEUE", "Every queue item needs a non-empty URI.", null)
                            return
                        }
                        val uri = Uri.parse(source)
                        val title = (raw["title"] as? String)?.takeIf { it.isNotBlank() }
                            ?: uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
                            ?: "Unknown track"
                        val metadata = MediaMetadata.Builder()
                            .setTitle(title)
                            .setArtist(raw["artist"] as? String)
                            .setAlbumTitle(raw["album"] as? String)
                            .apply {
                                val artwork = raw["artworkUri"] as? String
                                if (!artwork.isNullOrBlank()) setArtworkUri(Uri.parse(artwork))
                            }
                            .build()
                        items += MediaItem.Builder()
                            .setMediaId((raw["id"] as? String)?.takeIf { it.isNotBlank() } ?: source)
                            .setUri(uri)
                            .setMediaMetadata(metadata)
                            .build()
                    }

                    val oldIndex = connected.currentMediaItemIndex
                    val oldItem = connected.currentMediaItem
                    val oldPosition = connected.currentPosition.coerceAtLeast(0L)
                    val oldPlayIntent = connected.playWhenReady
                    if (oldItem == null || connected.mediaItemCount == 0 || oldIndex !in 0 until connected.mediaItemCount) {
                        connected.setMediaItems(items, 0, 0L)
                        connected.prepare()
                        if (oldPlayIntent) connected.play()
                        Media3PlaybackService.instance?.synchronizePreload(items)
                        result.success(true)
                        return
                    }

                    val oldIdentity = Media3QueueEntryIdentity(
                        mediaId = oldItem.mediaId,
                        uri = oldItem.localConfiguration?.uri?.toString().orEmpty(),
                    )
                    val reconciliation = Media3QueueReconciliationPolicy.resolve(
                        newQueue = items.map { item ->
                            Media3QueueEntryIdentity(
                                mediaId = item.mediaId,
                                uri = item.localConfiguration?.uri?.toString().orEmpty(),
                            )
                        },
                        oldIndex = oldIndex,
                        oldItem = oldIdentity,
                    )
                    val targetIndex = reconciliation.targetIndex

                    // Keep the current MediaItem instance attached to the active
                    // player whenever that occurrence survives the edit. Replacing
                    // the current item and seeking back to the same timestamp forces
                    // ExoPlayer to rebuffer; removing an upcoming queue row must not
                    // interrupt audible playback or transiently publish a paused UI.
                    val currentOccurrenceSurvives =
                        oldIdentity.mediaId == items[targetIndex].mediaId &&
                            oldIdentity.uri == items[targetIndex].localConfiguration?.uri?.toString().orEmpty()

                    connected.removeMediaItems(oldIndex + 1, connected.mediaItemCount)
                    connected.removeMediaItems(0, oldIndex)
                    if (!currentOccurrenceSurvives) {
                        // The old current track was removed. Reuse its player slot
                        // for the selected fallback and start that track at zero.
                        connected.replaceMediaItem(0, items[targetIndex])
                    }
                    if (targetIndex > 0) {
                        connected.addMediaItems(0, items.subList(0, targetIndex))
                    }
                    if (targetIndex < items.lastIndex) {
                        connected.addMediaItems(targetIndex + 1, items.subList(targetIndex + 1, items.size))
                    }
                    // A surviving current occurrence is automatically shifted to
                    // its new index by playlist edits. Do not seek it: preserving the
                    // live decoder avoids an audible dip and keeps position flowing.
                    if (!currentOccurrenceSurvives) {
                        connected.seekTo(targetIndex, 0L)
                    }
                    Media3PlaybackService.instance?.synchronizePreload(items)
                    result.success(true)
                }
                "clearQueue" -> {
                    ++queueLoadGeneration
                    Media3PlaybackService.instance?.clearPreload("bridge_clear_queue")
                    connected.stop()
                    connected.clearMediaItems()
                    result.success(true)
                }
                "skipToNext" -> {
                    val accepted = Media3PlaybackService.instance?.skipToNext() == true
                    if (accepted) result.success(true)
                    else result.error(
                        "MEDIA3_TRANSPORT_UNAVAILABLE",
                        "The active Media3 deck could not advance the queue.",
                        null,
                    )
                }
                "skipToPrevious" -> {
                    val accepted = Media3PlaybackService.instance?.skipToPrevious() == true
                    if (accepted) result.success(true)
                    else result.error(
                        "MEDIA3_TRANSPORT_UNAVAILABLE",
                        "The active Media3 deck could not return in the queue.",
                        null,
                    )
                }
                "setRepeatMode" -> {
                    val mode = call.argument<String>("mode")
                    val nativeMode = when (mode) {
                        "one" -> Player.REPEAT_MODE_ONE
                        "all" -> Player.REPEAT_MODE_ALL
                        "off" -> Player.REPEAT_MODE_OFF
                        else -> {
                            result.error("INVALID_REPEAT_MODE", "mode must be off, one, or all.", null)
                            return
                        }
                    }
                    val accepted = Media3PlaybackService.instance?.setRepeatMode(nativeMode) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_TRANSPORT_UNAVAILABLE", "Media3 repeat policy is unavailable.", null)
                }
                "setShuffleMode" -> {
                    val enabled = call.argument<Boolean>("enabled")
                    if (enabled == null) {
                        result.error("INVALID_SHUFFLE_MODE", "enabled must be a boolean.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setShuffleMode(enabled) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_TRANSPORT_UNAVAILABLE", "Media3 shuffle policy is unavailable.", null)
                }
                "setSource" -> {
                    val source = call.argument<String>("uri")
                    if (source.isNullOrBlank()) {
                        result.error("INVALID_URI", "A non-empty media URI is required.", null)
                        return
                    }
                    ++queueLoadGeneration
                    val uri = Uri.parse(source)
                    val title = uri.lastPathSegment?.substringAfterLast('/')
                        ?.takeIf { it.isNotBlank() }
                        ?: "Media3 Engine Lab test audio"
                    val item = MediaItem.Builder()
                        .setUri(uri)
                        .setMediaMetadata(MediaMetadata.Builder().setTitle(title).build())
                        .build()
                    // Single-source loads also invalidate any old incoming deck.
                    Media3PlaybackService.instance?.clearPreload("bridge_single_source_load")
                    connected.setMediaItem(item)
                    connected.prepare()
                    result.success(true)
                }
                "play" -> {
                    val service = Media3PlaybackService.instance
                    if (service?.isCommunicationActive() == true) {
                        result.error(
                            "PLAYBACK_BLOCKED_DURING_COMMUNICATION",
                            "Playback is paused while a phone or communication session is active.",
                            null,
                        )
                        return
                    }
                    if (service?.setAudioFocusHandling(true) != true) {
                        result.error(
                            "MEDIA3_FOCUS_UNAVAILABLE",
                            "Media3 could not safely acquire audio focus.",
                            null,
                        )
                        return
                    }
                    connected.play()
                    service.resumeCrossfade()
                    result.success(true)
                }
                "pause" -> {
                    // Stop both physical Media3 decks, including a standby
                    // deck that may be preparing outside an active fade.
                    Media3PlaybackService.instance?.pauseAllDecks()
                    Media3PlaybackService.instance?.stopAuxiliarySound()
                    Media3PlaybackService.instance?.stopVoiceCueSound()
                    Media3PlaybackService.instance?.stopTransitionPreview()
                    connected.pause()
                    result.success(true)
                }
                "stop" -> {
                    Media3PlaybackService.instance?.clearPreload("bridge_stop")
                    Media3PlaybackService.instance?.stopAuxiliarySound()
                    Media3PlaybackService.instance?.stopVoiceCueSound()
                    Media3PlaybackService.instance?.stopTransitionPreview()
                    connected.stop()
                    result.success(true)
                }
                "seekTo" -> {
                    val positionMs = call.argument<Number>("positionMs")?.toLong()
                    if (positionMs == null || positionMs < 0L) {
                        result.error("INVALID_POSITION", "positionMs must be non-negative.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.seekTo(positionMs)
                    if (accepted == false) {
                        result.error("MEDIA3_SEEK_FAILED", "The active Media3 deck rejected the seek.", null)
                    } else {
                        if (accepted == null) connected.seekTo(positionMs)
                        result.success(true)
                    }
                }
                "setPlaybackSpeed" -> {
                    val speed = call.argument<Number>("speed")?.toFloat()
                    if (speed == null || !speed.isFinite() || speed !in 0.5f..2.0f) {
                        result.error("INVALID_PLAYBACK_SPEED", "speed must be finite and between 0.5 and 2.0.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setPlaybackSpeed(speed) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_TRANSPORT_UNAVAILABLE", "Media3 playback speed is unavailable.", null)
                }
                "setPlaybackPitch" -> {
                    val pitch = call.argument<Number>("pitch")?.toFloat()
                    if (pitch == null || !pitch.isFinite() || pitch !in 0.5f..2.0f) {
                        result.error("INVALID_PLAYBACK_PITCH", "pitch must be finite and between 0.5 and 2.0.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setPlaybackPitch(pitch) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_TRANSPORT_UNAVAILABLE", "Media3 playback pitch is unavailable.", null)
                }
                "setDeckPlaybackSpeeds" -> {
                    val active = call.argument<Number>("activeSpeed")?.toFloat()
                    val standby = call.argument<Number>("standbySpeed")?.toFloat()
                    if (active == null || standby == null ||
                        !active.isFinite() || active !in 0.5f..2.0f ||
                        !standby.isFinite() || standby !in 0.5f..2.0f
                    ) {
                        result.error(
                            "INVALID_DECK_PLAYBACK_SPEED",
                            "Both deck speeds must be finite and between 0.5 and 2.0.",
                            null,
                        )
                        return
                    }
                    val accepted = Media3PlaybackService.instance
                        ?.setDeckPlaybackSpeeds(active, standby) == true
                    if (accepted) result.success(true)
                    else result.error(
                        "MEDIA3_TRANSPORT_UNAVAILABLE",
                        "Independent Media3 deck speed control is unavailable.",
                        null,
                    )
                }
                "setDeckPlaybackParameters" -> {
                    val activeSpeed = call.argument<Number>("activeSpeed")?.toFloat()
                    val activePitch = call.argument<Number>("activePitch")?.toFloat()
                    val standbySpeed = call.argument<Number>("standbySpeed")?.toFloat()
                    val standbyPitch = call.argument<Number>("standbyPitch")?.toFloat()
                    val activeValid = activeSpeed != null && activePitch != null &&
                        Media3DeckPlaybackParametersPolicy.create(activeSpeed, activePitch) != null
                    val standbyValid = standbySpeed != null && standbyPitch != null &&
                        Media3DeckPlaybackParametersPolicy.create(standbySpeed, standbyPitch) != null
                    if (!activeValid || !standbyValid) {
                        result.error(
                            "INVALID_DECK_PLAYBACK_PARAMETERS",
                            "Active and standby speed/pitch values must be finite and between 0.5 and 2.0.",
                            null,
                        )
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDeckPlaybackParameters(
                        activeSpeed!!, activePitch!!, standbySpeed!!, standbyPitch!!,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error(
                        "MEDIA3_TRANSPORT_UNAVAILABLE",
                        "Independent Media3 deck playback parameters are unavailable.",
                        null,
                    )
                }
                "setDeckEqOverlay" -> {
                    val deck = call.argument<String>("deck")
                    val centers = call.argument<List<Number>>("centersHz")?.map { it.toDouble() }
                    val gains = call.argument<List<Number>>("gainsDb")?.map { it.toDouble() }
                    if (deck == null || deck !in setOf("active", "standby") ||
                        centers.isNullOrEmpty() || gains.isNullOrEmpty() ||
                        centers.size != gains.size || centers.size > 31 ||
                        centers.any { !it.isFinite() || it !in 20.0..20000.0 } ||
                        gains.any { !it.isFinite() || it !in -12.0..12.0 } ||
                        centers.zipWithNext().any { it.first >= it.second }
                    ) {
                        result.error(
                            "INVALID_DECK_EQ_OVERLAY",
                            "A valid active/standby deck and 1–31 EQ bands are required; frequency must be 20–20000 Hz and gain -12–12 dB.",
                            null,
                        )
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDeckEqOverlay(
                        deck!!,
                        centers.toDoubleArray(),
                        gains.toDoubleArray(),
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_DSP_UNAVAILABLE", "The deck EQ overlay could not be applied.", null)
                }
                "clearDeckEqOverlay" -> {
                    val deck = call.argument<String>("deck")
                    if (deck == null || deck !in setOf("active", "standby")) {
                        result.error("INVALID_DECK_EQ_OVERLAY", "deck must be active or standby.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.clearDeckEqOverlay(deck!!) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_DSP_UNAVAILABLE", "The deck EQ overlay could not be cleared.", null)
                }
                "setDjDeckEq" -> {
                    val deckId = call.argument<String>("deckId")
                    val centers = call.argument<List<Number>>("centersHz")?.map { it.toDouble() }
                    val gains = call.argument<List<Number>>("gainsDb")?.map { it.toDouble() }
                    if (deckId !in setOf("A", "B") ||
                        centers == null || centers.size != 3 ||
                        gains == null || gains.size != 3 ||
                        centers.any { !it.isFinite() || it !in 20.0..20000.0 } ||
                        gains.any { !it.isFinite() || it !in -12.0..12.0 } ||
                        centers.zipWithNext().any { it.first >= it.second }
                    ) {
                        result.error("INVALID_DJ_DECK_EQ", "Physical deck A/B and three ordered EQ bands with gains -12 to +12 dB are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDjDeckEq(
                        deckId!!, centers.toDoubleArray(), gains.toDoubleArray(),
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_DSP_UNAVAILABLE", "DJ deck EQ could not be applied.", null)
                }
                "clearDjDeckEq" -> {
                    val deckId = call.argument<String>("deckId")
                    if (deckId !in setOf("A", "B")) {
                        result.error("INVALID_DJ_DECK_EQ", "deckId must be A or B.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.clearDjDeckEq(deckId!!) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_DSP_UNAVAILABLE", "DJ deck EQ could not be reset.", null)
                }
                "setDjDeckFilter" -> {
                    val deckId = call.argument<String>("deckId")
                    val type = call.argument<Number>("type")?.toInt()
                    val cutoffHz = call.argument<Number>("cutoffHz")?.toDouble()
                    if (deckId !in setOf("A", "B") || type !in setOf(0, 3, 4) ||
                        cutoffHz == null || !cutoffHz.isFinite() || cutoffHz !in 40.0..18000.0
                    ) {
                        result.error("INVALID_DJ_DECK_FILTER", "Physical deck A/B, filter type 0/3/4 and cutoff 40–18000 Hz are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDjDeckFilter(deckId!!, type!!, cutoffHz) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_DSP_UNAVAILABLE", "DJ deck filter could not be applied.", null)
                }
                "setAutomaticDjFx" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    val mode = call.argument<Number>("mode")?.toInt()
                    val wet = call.argument<Number>("wet")?.toFloat()
                    val feedback = call.argument<Number>("feedback")?.toFloat()
                    val delayMs = call.argument<Number>("delayMs")?.toFloat()
                    val rateHz = call.argument<Number>("rateHz")?.toFloat()
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank() ||
                        mode == null || mode !in 0..3 ||
                        wet == null || !wet.isFinite() || wet !in 0f..0.7f ||
                        feedback == null || !feedback.isFinite() || feedback !in 0f..0.65f ||
                        delayMs == null || !delayMs.isFinite() || delayMs !in 40f..650f ||
                        rateHz == null || !rateHz.isFinite() || rateHz !in 0.05f..3f
                    ) {
                        result.error("INVALID_AUTOMATIC_DJ_FX", "A physical deck, media identity and bounded PCM effect parameters are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setAutomaticDjFx(
                        deckId!!, expectedMediaId, mode, wet, feedback, delayMs, rateHz,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("AUTOMATIC_DJ_FX_REJECTED", "The deck is not playing the expected track or its PCM effects processor is unavailable.", null)
                }
                "clearAutomaticDjFx" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank()) {
                        result.error("INVALID_AUTOMATIC_DJ_FX", "A physical deck and media identity are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.clearAutomaticDjFx(deckId!!, expectedMediaId) == true
                    if (accepted) result.success(true)
                    else result.error("AUTOMATIC_DJ_FX_REJECTED", "The deck identity changed or its PCM effects processor is unavailable.", null)
                }
                "previewTransition" -> {
                    val outRaw = call.argument<String>("outgoingUri")
                    val inRaw = call.argument<String>("incomingUri")
                    val outUri = outRaw?.takeIf { it.isNotBlank() }?.let(Uri::parse)
                    val inUri = inRaw?.takeIf { it.isNotBlank() }?.let(Uri::parse)
                    val outMs = call.argument<Number>("outgoingStartMs")?.toLong()
                    val inMs = call.argument<Number>("incomingStartMs")?.toLong()
                    val durationMs = call.argument<Number>("durationMs")?.toLong()
                    val sessionId = call.argument<Number>("sessionId")?.toLong()
                    val strategy = call.argument<String>("strategy")
                    val mode = call.argument<String>("mode")
                    val sfxRaw = call.argument<String>("sfxUri")
                    val sfxUri = sfxRaw?.takeIf { it.isNotBlank() }?.let(Uri::parse)
                    val sfxDurationMs = call.argument<Number>("sfxDurationMs")?.toLong() ?: 0L
                    val sfxTriggerOffsetMs = call.argument<Number>("sfxTriggerOffsetMs")?.toLong() ?: 0L
                    val sfxGain = call.argument<Number>("sfxGain")?.toFloat() ?: 0.08f
                    val sfxFadeInMs = call.argument<Number>("sfxFadeInMs")?.toLong() ?: 80L
                    val sfxFadeOutMs = call.argument<Number>("sfxFadeOutMs")?.toLong() ?: 300L
                    val validSfx = sfxUri == null || (
                        sfxUri.isHierarchical && sfxUri.scheme in setOf("asset", "file", "content", "http", "https") &&
                        mode == "transition" && sfxDurationMs in 1L..30000L &&
                        sfxTriggerOffsetMs in 0L until (durationMs ?: 0L) &&
                        sfxGain.isFinite() && sfxGain in 0f..0.12f &&
                        sfxFadeInMs in 0L..sfxDurationMs && sfxFadeOutMs in 0L..sfxDurationMs &&
                        sfxFadeInMs + sfxFadeOutMs <= sfxDurationMs
                    )
                    if (outUri == null || inUri == null || outMs == null || inMs == null ||
                        durationMs == null || sessionId == null || sessionId <= 0L || strategy == null || mode !in setOf("transition", "outgoing", "incoming") ||
                        strategy !in setOf("outroIntro", "phraseBlend", "breakdownDrop", "beatBlend", "energyBridge", "safeCrossfade") ||
                        outMs < 0L || inMs < 0L || durationMs !in 2000L..15000L || !validSfx
                    ) {
                        result.error("INVALID_TRANSITION_PREVIEW", "Supported track URIs, non-negative cues, a 2–15 second blend and a valid optional SFX cue are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.playTransitionPreview(
                        outUri, inUri, outMs, inMs, durationMs, sessionId, strategy, mode!!,
                        sfxUri, sfxDurationMs, sfxTriggerOffsetMs, sfxGain, sfxFadeInMs, sfxFadeOutMs,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_PREVIEW_UNAVAILABLE", "The isolated DSP preview could not start.", null)
                }
                "pauseTransitionPreview" -> {
                    val sessionId = call.argument<Number>("sessionId")?.toLong()
                    val accepted = sessionId != null && sessionId > 0L &&
                        Media3PlaybackService.instance?.pauseTransitionPreview(sessionId) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_PREVIEW_TRANSPORT_REJECTED", "No active preview could be paused.", null)
                }
                "resumeTransitionPreview" -> {
                    val sessionId = call.argument<Number>("sessionId")?.toLong()
                    val accepted = sessionId != null && sessionId > 0L &&
                        Media3PlaybackService.instance?.resumeTransitionPreview(sessionId) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_PREVIEW_TRANSPORT_REJECTED", "The preview is not paused or cannot be resumed.", null)
                }
                "seekTransitionPreview" -> {
                    val positionMs = call.argument<Number>("positionMs")?.toLong()
                    if (positionMs == null || positionMs < 0L) {
                        result.error("INVALID_PREVIEW_POSITION", "positionMs must be non-negative.", null)
                        return
                    }
                    val sessionId = call.argument<Number>("sessionId")?.toLong()
                    val accepted = sessionId != null && sessionId > 0L &&
                        Media3PlaybackService.instance?.seekTransitionPreview(sessionId, positionMs) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_PREVIEW_TRANSPORT_REJECTED", "The active preview rejected the seek.", null)
                }
                "stopTransitionPreview" -> {
                    val sessionId = call.argument<Number>("sessionId")?.toLong()
                    val accepted = if (sessionId == null || sessionId <= 0L) {
                        Media3PlaybackService.instance?.stopTransitionPreview() == true
                    } else {
                        Media3PlaybackService.instance?.stopTransitionPreview(sessionId) == true
                    }
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_PREVIEW_UNAVAILABLE", "The preview could not be stopped.", null)
                }
                "playAuxiliarySound" -> {
                    val source = call.argument<String>("uri")
                    val volume = call.argument<Number>("volume")?.toFloat()
                    val startPositionMs = call.argument<Number>("startPositionMs")?.toLong() ?: 0L
                    val endPositionMs = call.argument<Number>("endPositionMs")?.toLong()
                    val uri = source?.takeIf { it.isNotBlank() }?.let { Uri.parse(it) }
                    if (uri == null || uri.scheme !in setOf("asset", "file", "content", "http", "https") ||
                        volume == null || !volume.isFinite() || volume !in 0f..1f ||
                        startPositionMs < 0L || (endPositionMs != null && endPositionMs <= startPositionMs)
                    ) {
                        result.error("INVALID_AUXILIARY_SOUND", "A supported URI and volume from 0 to 1 are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.playAuxiliarySound(uri, volume, startPositionMs, endPositionMs) == true
                    if (accepted) {
                        publishState()
                        result.success(true)
                    } else {
                        result.error("MEDIA3_AUXILIARY_UNAVAILABLE", "The auxiliary Media3 player is unavailable.", null)
                    }
                }
                "setAuxiliarySoundVolume" -> {
                    val volume = call.argument<Number>("volume")?.toFloat()
                    if (volume == null || !volume.isFinite() || volume !in 0f..1f) {
                        result.error("INVALID_AUXILIARY_VOLUME", "Volume must be finite and between 0 and 1.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setAuxiliarySoundVolume(volume) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_AUXILIARY_UNAVAILABLE", "The auxiliary Media3 player is unavailable.", null)
                }
                "stopAuxiliarySound" -> {
                    val accepted = Media3PlaybackService.instance?.stopAuxiliarySound() == true
                    if (accepted) {
                        publishState()
                        result.success(true)
                    } else {
                        result.error("MEDIA3_AUXILIARY_UNAVAILABLE", "The auxiliary Media3 player is unavailable.", null)
                    }
                }
                "playVoiceCueSound" -> {
                    val source = call.argument<String>("uri")
                    val volume = call.argument<Number>("volume")?.toFloat() ?: 1f
                    val uri = source?.takeIf { it.isNotBlank() }?.let { Uri.parse(it) }
                    if (uri == null || uri.scheme !in setOf("asset", "file", "content", "http", "https") ||
                        !volume.isFinite() || volume !in 0f..1f
                    ) {
                        result.error("INVALID_VOICE_CUE", "A supported URI and volume from 0 to 1 are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.playVoiceCueSound(uri, volume) == true
                    if (accepted) {
                        publishState()
                        result.success(true)
                    } else {
                        result.error("MEDIA3_VOICE_CUE_UNAVAILABLE", "The Media3 voice-cue player is unavailable.", null)
                    }
                }
                "stopVoiceCueSound" -> {
                    val accepted = Media3PlaybackService.instance?.stopVoiceCueSound() == true
                    if (accepted) {
                        publishState()
                        result.success(true)
                    } else {
                        result.error("MEDIA3_VOICE_CUE_UNAVAILABLE", "The Media3 voice cue could not be stopped.", null)
                    }
                }
                "setAudioFocusHandling" -> {
                    val enabled = call.argument<Boolean>("enabled")
                    if (enabled == null) {
                        result.error("INVALID_AUDIO_FOCUS_POLICY", "An enabled boolean is required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setAudioFocusHandling(enabled) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_FOCUS_UNAVAILABLE", "Media3 audio-focus policy is unavailable.", null)
                }
                "enableDjDualDeckMode" -> {
                    val accepted = Media3PlaybackService.instance?.enableDjDualDeckMode() == true
                    if (accepted) result.success(true)
                    else result.error(
                        "DJ_DECK_MODE_UNAVAILABLE",
                        "DJ dual-deck mode could not be enabled while a transition or prepared incoming deck is active.",
                        null,
                    )
                }
                "disableDjDualDeckMode" -> {
                    val accepted = Media3PlaybackService.instance?.disableDjDualDeckMode() == true
                    if (accepted) result.success(true)
                    else result.error(
                        "DJ_DECK_MODE_BUSY",
                        "DJ dual-deck mode cannot be disabled during an active handoff.",
                        null,
                    )
                }
                "setDjCrossfader" -> {
                    val position = call.argument<Number>("position")?.toFloat()
                    if (position == null || !position.isFinite() || position !in 0f..1f) {
                        result.error(
                            "INVALID_DJ_CROSSFADER",
                            "Crossfader position must be finite and between 0 and 1.",
                            null,
                        )
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDjCrossfader(position) == true
                    if (accepted) result.success(true)
                    else result.error(
                        "DJ_CROSSFADER_REJECTED",
                        "The DJ crossfader is unavailable outside DJ mode or during an active handoff.",
                        null,
                    )
                }
                "setAutomaticDjPairGains" -> {
                    val activeGain = call.argument<Number>("activeGain")?.toFloat()
                    val standbyGain = call.argument<Number>("standbyGain")?.toFloat()
                    if (activeGain == null || standbyGain == null ||
                        !activeGain.isFinite() || !standbyGain.isFinite() ||
                        activeGain !in 0.5f..1.4126f || standbyGain !in 0.5f..1.4126f
                    ) {
                        result.error("INVALID_AUTOMATIC_DJ_GAIN", "Pair gains must be finite and between 0.5 and 1.4126.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setAutomaticDjPairGains(activeGain, standbyGain) == true
                    if (accepted) result.success(true)
                    else result.error("AUTOMATIC_DJ_GAIN_REJECTED", "Automatic pair gain is only available for a prepared DJ transition.", null)
                }
                "clearAutomaticDjPairGains" -> {
                    val accepted = Media3PlaybackService.instance?.clearAutomaticDjPairGains() == true
                    if (accepted) result.success(true)
                    else result.error("AUTOMATIC_DJ_GAIN_CLEAR_REJECTED", "Media3 gain policy is unavailable.", null)
                }
                "setDjDeckChannelGain" -> {
                    val deckId = call.argument<String>("deckId")
                    val gain = call.argument<Number>("gain")?.toFloat()
                    if (deckId !in setOf("A", "B") || gain == null ||
                        !gain.isFinite() || gain !in 0f..1f
                    ) {
                        result.error("INVALID_DJ_CHANNEL_GAIN", "A physical deck and finite gain from 0 to 1 are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDjDeckChannelGain(deckId!!, gain) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_CHANNEL_GAIN_REJECTED", "Channel gain is unavailable outside DJ mode or during a handoff.", null)
                }
                "loadDjDeck" -> {
                    val deckId = call.argument<String>("deckId")
                    val rawItems = call.argument<List<Map<String, Any?>>>("items")
                    val startIndex = call.argument<Number>("startIndex")?.toInt() ?: 0
                    if (deckId !in setOf("A", "B") || rawItems.isNullOrEmpty() ||
                        startIndex !in rawItems.indices
                    ) {
                        result.error("INVALID_DJ_DECK_QUEUE", "A physical A/B deck and non-empty queue with a valid start index are required.", null)
                        return
                    }
                    val items = mutableListOf<MediaItem>()
                    for (raw in rawItems) {
                        val source = raw["uri"] as? String
                        if (source.isNullOrBlank()) {
                            result.error("INVALID_DJ_DECK_QUEUE", "Every deck queue item needs a non-empty URI.", null)
                            return
                        }
                        val uri = Uri.parse(source)
                        val title = (raw["title"] as? String)?.takeIf { it.isNotBlank() }
                            ?: uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
                            ?: "Unknown track"
                        val metadata = MediaMetadata.Builder()
                            .setTitle(title)
                            .setArtist(raw["artist"] as? String)
                            .setAlbumTitle(raw["album"] as? String)
                            .apply {
                                val artwork = raw["artworkUri"] as? String
                                if (!artwork.isNullOrBlank()) setArtworkUri(Uri.parse(artwork))
                            }
                            .build()
                        items += MediaItem.Builder()
                            .setMediaId((raw["id"] as? String)?.takeIf { it.isNotBlank() } ?: source)
                            .setUri(uri)
                            .setMediaMetadata(metadata)
                            .build()
                    }
                    val accepted = Media3PlaybackService.instance?.loadDjDeck(
                        deckId!!,
                        items,
                        startIndex,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_DECK_LOAD_REJECTED", "The selected physical deck could not load its independent queue.", null)
                }
                "playDjDeck" -> {
                    val deckId = call.argument<String>("deckId")
                    if (deckId !in setOf("A", "B")) {
                        result.error("INVALID_DJ_DECK", "deckId must be A or B.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.playDjDeck(deckId!!) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_DECK_PLAY_REJECTED", "The deck is not ready or playback is blocked by an active communication session.", null)
                }
                "pauseDjDeck" -> {
                    val deckId = call.argument<String>("deckId")
                    if (deckId !in setOf("A", "B")) {
                        result.error("INVALID_DJ_DECK", "deckId must be A or B.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.pauseDjDeck(deckId!!) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_DECK_PAUSE_REJECTED", "The selected physical deck could not be paused.", null)
                }
                "seekDjDeck" -> {
                    val deckId = call.argument<String>("deckId")
                    val positionMs = call.argument<Number>("positionMs")?.toLong()
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || positionMs == null ||
                        positionMs < 0L || expectedMediaId.isNullOrBlank()
                    ) {
                        result.error("INVALID_DJ_DECK_SEEK", "A physical deck, nonnegative position and expected media ID are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.seekDjDeck(
                        deckId!!,
                        positionMs,
                        expectedMediaId,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_DECK_SEEK_REJECTED", "The deck identity changed or the requested position is invalid.", null)
                }
                "abortDjScratchReleaseCapture" -> {
                    Media3PlaybackService.instance?.abortDjScratchReleaseCapture()
                    result.success(true)
                }
                "beginDjScratchReleaseCapture" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank()) {
                        result.error("INVALID_DJ_SCRATCH_RELEASE", "A physical deck and expected media ID are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance
                        ?.beginDjScratchReleaseCapture(deckId!!, expectedMediaId) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_SCRATCH_RELEASE_REJECTED", "The deck is not eligible for a scratch release capture.", null)
                }
                "transferDjScratchReleaseTail" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank()) {
                        result.error("INVALID_DJ_SCRATCH_RELEASE", "A physical deck and expected media ID are required.", null)
                        return
                    }
                    val service = Media3PlaybackService.instance
                    if (service == null || !service.transferDjScratchReleaseTailAsync(deckId!!, expectedMediaId) { outcome ->
                            if (outcome == com.aetherion.resonate.dsp.DjScratchReleaseLifecycle.Result.READY_FOR_RELEASE) {
                                result.success(outcome.name)
                            } else {
                                result.error("DJ_SCRATCH_RELEASE_FAILED", outcome.name, null)
                            }
                        }
                    ) {
                        result.error("DJ_SCRATCH_RELEASE_BUSY", "The scratch release transfer could not be scheduled.", null)
                    }
                }
                "requestDjScratchRelease" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    val cursorMediaTimeUs = call.argument<Number>("cursorMediaTimeUs")?.toLong()
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank() ||
                        cursorMediaTimeUs == null || cursorMediaTimeUs < 0L
                    ) {
                        result.error("INVALID_DJ_SCRATCH_RELEASE", "A physical deck, media ID and nonnegative cursor time are required.", null)
                        return
                    }
                    val outcome = Media3PlaybackService.instance?.requestDjScratchRelease(
                        deckId!!, expectedMediaId, cursorMediaTimeUs,
                    )
                    if (outcome == null) result.error("DJ_SCRATCH_RELEASE_UNAVAILABLE", "The native release lifecycle is unavailable.", null)
                    else result.success(outcome.name)
                }
                "observeDjScratchReleasePcm" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank()) {
                        result.error("INVALID_DJ_SCRATCH_RELEASE", "A physical deck and expected media ID are required.", null)
                        return
                    }
                    val outcome = Media3PlaybackService.instance?.observeDjScratchReleasePcm(deckId!!, expectedMediaId)
                    if (outcome == null) result.error("DJ_SCRATCH_RELEASE_UNAVAILABLE", "The native release lifecycle is unavailable.", null)
                    else result.success(outcome.name)
                }
                "advanceDjScratchReleaseCrossfade" -> {
                    val progress = call.argument<Number>("progress")?.toFloat()
                    if (progress == null || !progress.isFinite() || progress !in 0f..1f) {
                        result.error("INVALID_DJ_SCRATCH_RELEASE_PROGRESS", "Progress must be finite and between zero and one.", null)
                        return
                    }
                    val outcome = Media3PlaybackService.instance?.advanceDjScratchReleaseCrossfade(progress)
                    if (outcome == null) result.error("DJ_SCRATCH_RELEASE_UNAVAILABLE", "The native release lifecycle is unavailable.", null)
                    else result.success(outcome.name)
                }
                "isDjScratchControlReady" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank()) {
                        result.error(
                            "INVALID_DJ_SCRATCH_READINESS_QUERY",
                            "A physical deck and expected media identity are required.",
                            null,
                        )
                        return
                    }
                    result.success(
                        Media3PlaybackService.instance?.isDjScratchControlReady(
                            deckId!!, expectedMediaId,
                        ) == true,
                    )
                }
                "isDjScratchReleaseDrained" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank()) {
                        result.error("INVALID_DJ_SCRATCH_RELEASE", "A physical deck and media identity are required.", null)
                        return
                    }
                    result.success(
                        Media3PlaybackService.instance?.isDjScratchReleaseDrained(
                            deckId!!, expectedMediaId,
                        ) == true,
                    )
                }
                "isDjScratchReleaseInFlight" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank()) {
                        result.error("INVALID_DJ_SCRATCH_RELEASE", "A physical deck and media identity are required.", null)
                        return
                    }
                    result.success(
                        Media3PlaybackService.instance?.isDjScratchReleaseInFlight(
                            deckId!!, expectedMediaId,
                        ) == true,
                    )
                }
                "getDjScratchCursorMediaTimeUs" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank()) {
                        result.error("INVALID_DJ_SCRATCH_CURSOR", "A physical deck and media identity are required.", null)
                        return
                    }
                    result.success(
                        Media3PlaybackService.instance?.getDjScratchCursorMediaTimeUs(
                            deckId!!, expectedMediaId,
                        ),
                    )
                }
                "setDjScratchControl" -> {
                    val deckId = call.argument<String>("deckId")
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    val active = call.argument<Boolean>("active")
                    val velocity = call.argument<Number>("velocity")?.toDouble()
                    val anchorMediaTimeUs = call.argument<Number>("anchorMediaTimeUs")?.toLong()
                    if (deckId !in setOf("A", "B") || expectedMediaId.isNullOrBlank() ||
                        active == null || velocity == null || !velocity.isFinite() ||
                        kotlin.math.abs(velocity) > 4.0 || anchorMediaTimeUs == null ||
                        anchorMediaTimeUs < 0L
                    ) {
                        result.error(
                            "INVALID_DJ_SCRATCH_CONTROL",
                            "A physical deck, media identity, finite velocity within ±4x and nonnegative anchor are required.",
                            null,
                        )
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDjScratchControl(
                        deckId!!, expectedMediaId, active, velocity, anchorMediaTimeUs,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error(
                        "DJ_SCRATCH_CONTROL_REJECTED",
                        "The physical deck is not playing the expected track or DJ scratch control is unavailable.",
                        null,
                    )
                }
                "setAutomaticDjLoopRange" -> {
                    val deckId = call.argument<String>("deckId")
                    val startMs = call.argument<Number>("startMs")?.toLong()
                    val endMs = call.argument<Number>("endMs")?.toLong()
                    val triggerAtMs = call.argument<Number>("triggerAtMs")?.toLong()
                    val repeatCount = call.argument<Number>("repeatCount")?.toInt()
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || startMs == null || endMs == null ||
                        triggerAtMs == null || repeatCount == null || startMs < 0L ||
                        endMs <= startMs || triggerAtMs < startMs || triggerAtMs > endMs ||
                        repeatCount !in 1..2 || expectedMediaId.isNullOrBlank()
                    ) {
                        result.error("INVALID_AUTOMATIC_DJ_LOOP", "A physical active deck, ordered loop points, an in-range trigger, one or two repeats and media identity are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setAutomaticDjLoopRange(
                        deckId!!, startMs, endMs, triggerAtMs, repeatCount, expectedMediaId,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("AUTOMATIC_DJ_LOOP_REJECTED", "The active Media3 deck rejected the bounded automatic loop.", null)
                }
                "setDjDeckLoopRange" -> {
                    val deckId = call.argument<String>("deckId")
                    val startMs = call.argument<Number>("startMs")?.toLong()
                    val endMs = call.argument<Number>("endMs")?.toLong()
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    if (deckId !in setOf("A", "B") || startMs == null || endMs == null ||
                        startMs < 0L || endMs <= startMs || expectedMediaId.isNullOrBlank()
                    ) {
                        result.error("INVALID_DJ_DECK_LOOP", "A physical deck, ordered nonnegative loop points and expected media ID are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDjDeckLoopRange(
                        deckId!!, startMs, endMs, expectedMediaId,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_DECK_LOOP_REJECTED", "The native deck rejected the loop range or its media identity changed.", null)
                }
                "clearDjDeckLoop" -> {
                    val deckId = call.argument<String>("deckId")
                    if (deckId !in setOf("A", "B")) {
                        result.error("INVALID_DJ_DECK_LOOP", "deckId must be A or B.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.clearDjDeckLoop(deckId!!) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_DECK_LOOP_CLEAR_REJECTED", "The native deck loop could not be cleared.", null)
                }
                "clearDjDeck" -> {
                    val deckId = call.argument<String>("deckId")
                    if (deckId == null || deckId !in setOf("A", "B")) {
                        result.error("INVALID_DJ_DECK", "deckId must be A or B.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.clearDjDeck(deckId) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_DECK_CLEAR_REJECTED", "The selected physical deck could not be cleared.", null)
                }
                "setDjDeckPlaybackParameters" -> {
                    val deckId = call.argument<String>("deckId")
                    val speed = call.argument<Number>("speed")?.toFloat()
                    val pitch = call.argument<Number>("pitch")?.toFloat()
                    if (deckId == null || deckId !in setOf("A", "B") ||
                        speed == null || pitch == null ||
                        Media3DeckPlaybackParametersPolicy.create(speed, pitch) == null
                    ) {
                        result.error("INVALID_DJ_DECK_PARAMETERS", "A physical deck and finite speed/pitch values from 0.5 to 2.0 are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setDjDeckPlaybackParameters(
                        deckId,
                        speed,
                        pitch,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("DJ_DECK_PARAMETERS_REJECTED", "The selected deck parameters could not be applied.", null)
                }
                "setVolume" -> {
                    val volume = call.argument<Number>("value")?.toFloat()
                    if (volume == null || !volume.isFinite()) {
                        result.error("INVALID_VOLUME", "A finite volume value is required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setMasterVolume(
                        volume.coerceIn(0f, 1f),
                    ) ?: run {
                        // Defensive fallback if the service is being torn down.
                        connected.volume = volume.coerceIn(0f, 1f)
                        true
                    }
                    result.success(accepted)
                }
                "setGainFactors" -> {
                    val trackLevel = call.argument<Number>("trackLevel")?.toFloat()
                    val preamp = call.argument<Number>("preamp")?.toFloat()
                    val sleepFade = call.argument<Number>("sleepFade")?.toFloat()
                    val focusDuck = call.argument<Number>("focusDuck")?.toFloat()
                    val normalizedFactors = listOf(trackLevel, sleepFade, focusDuck)
                    if (normalizedFactors.any { it == null || !it.isFinite() || it !in 0f..1f } ||
                        preamp == null || !preamp.isFinite() || preamp !in 0f..4f
                    ) {
                        result.error(
                            "INVALID_GAIN_FACTORS",
                            "Track level, sleep fade, and focus duck must be 0–1; preamp must be 0–4.",
                            null,
                        )
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setGainFactors(
                        trackLevel = trackLevel!!,
                        preamp = preamp!!,
                        sleepFade = sleepFade!!,
                        focusDuck = focusDuck!!,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_GAIN_UNAVAILABLE", "Media3 gain policy is unavailable.", null)
                }
                "preloadNext" -> {
                    val raw = call.argument<Map<String, Any?>>("item")
                    val source = raw?.get("uri") as? String
                    if (raw == null || source.isNullOrBlank()) {
                        result.error("INVALID_URI", "An incoming queue item with a URI is required.", null)
                        return
                    }
                    val rawItems = call.argument<List<Map<String, Any?>>>("items")
                    val startIndex = call.argument<Number>("startIndex")?.toInt() ?: 0
                    val startPositionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                    val descriptors = rawItems ?: listOf(raw)
                    if (descriptors.isEmpty() || startIndex !in descriptors.indices) {
                        result.error("INVALID_QUEUE", "Incoming queue must not be empty and must have a valid start index.", null)
                        return
                    }
                    if (startPositionMs < 0L) {
                        result.error("INVALID_PRELOAD_POSITION", "Incoming start position must not be negative.", null)
                        return
                    }
                    val items = mutableListOf<MediaItem>()
                    for (descriptor in descriptors) {
                        val descriptorUri = descriptor["uri"] as? String
                        if (descriptorUri.isNullOrBlank()) {
                            result.error("INVALID_QUEUE", "Every incoming queue item needs a URI.", null)
                            return
                        }
                        val metadata = MediaMetadata.Builder()
                            .setTitle((descriptor["title"] as? String)?.takeIf { it.isNotBlank() } ?: "Unknown track")
                            .setArtist(descriptor["artist"] as? String)
                            .setAlbumTitle(descriptor["album"] as? String)
                            .apply {
                                val artwork = descriptor["artworkUri"] as? String
                                if (!artwork.isNullOrBlank()) setArtworkUri(Uri.parse(artwork))
                            }
                            .build()
                        items += MediaItem.Builder()
                            .setMediaId((descriptor["id"] as? String)?.takeIf { it.isNotBlank() } ?: descriptorUri)
                            .setUri(Uri.parse(descriptorUri))
                            .setMediaMetadata(metadata)
                            .build()
                    }
                    val incoming = items[startIndex]
                    if (incoming.mediaId != ((raw["id"] as? String)?.takeIf { it.isNotBlank() } ?: source) ||
                        incoming.localConfiguration?.uri?.toString() != source
                    ) {
                        result.error("INVALID_QUEUE_INDEX", "The selected queue occurrence must match the incoming item.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.preloadNext(
                        items,
                        startIndex,
                        startPositionMs,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("MEDIA3_PRELOAD_FAILED", "The incoming deck could not be prepared.", null)
                }
                "seekStandby" -> {
                    val positionMs = call.argument<Number>("positionMs")?.toLong()
                    val expectedMediaId = call.argument<String>("expectedMediaId")
                    val expectedQueueIndex = call.argument<Number>("expectedQueueIndex")?.toInt()
                    if (positionMs == null || positionMs < 0L || expectedMediaId.isNullOrBlank() ||
                        expectedQueueIndex == null || expectedQueueIndex < 0
                    ) {
                        result.error("INVALID_STANDBY_SEEK", "A nonnegative position and expected incoming media ID are required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.seekStandby(
                        positionMs,
                        expectedMediaId,
                        expectedQueueIndex,
                    ) == true
                    if (accepted) result.success(true)
                    else result.error("STANDBY_SEEK_REJECTED", "The incoming deck is not safely cueable or its identity changed.", null)
                }
                "setCrossfadeCurve" -> {
                    val curve = call.argument<String>("curve")
                    if (curve == null || curve !in Media3CrossfadeEnvelope.supportedCurves) {
                        result.error("INVALID_CROSSFADE_CURVE", "A supported crossfade curve is required.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.setCrossfadeCurve(curve) == true
                    if (accepted) result.success(true)
                    else result.error("CROSSFADE_CURVE_REJECTED", "The native crossfade engine is unavailable.", null)
                }
                "crossfade" -> {
                    val durationMs = call.argument<Number>("durationMs")?.toLong()
                    if (durationMs == null || durationMs !in 250L..Int.MAX_VALUE.toLong()) {
                        result.error("INVALID_CROSSFADE_DURATION", "Crossfade duration must be positive and fit the supported millisecond timeline.", null)
                        return
                    }
                    val accepted = Media3PlaybackService.instance?.startCrossfade(durationMs) == true
                    if (accepted) result.success(true)
                    else result.error("CROSSFADE_NOT_READY", "Load an incoming track and wait until it is ready.", null)
                }
                "cancelCrossfade" -> result.success(Media3PlaybackService.instance?.cancelCrossfade() == true)
                "crossfadeState" -> result.success(Media3PlaybackService.instance?.crossfadeState()
                    ?: mapOf("status" to "service_unavailable"))
                "getState" -> result.success(stateSnapshot(connected))
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("MEDIA3_COMMAND_FAILED", error.message, null)
        }
    }

    private fun ensureConnected(onReady: (MediaController?) -> Unit) {
        if (released) {
            onReady(null)
            return
        }
        controller?.let {
            awaitCanonicalDeckBinding(it, 0, onReady)
            return
        }

        val future = controllerFuture ?: try {
            MediaController.Builder(
                applicationContext,
                SessionToken(applicationContext, ComponentName(applicationContext, Media3PlaybackService::class.java)),
            ).buildAsync().also { controllerFuture = it }
        } catch (error: Exception) {
            android.util.Log.e("ResonateMedia3", "Could not create Media3 controller connection", error)
            onReady(null)
            return
        }

        future.addListener({
            if (released) {
                onReady(null)
                return@addListener
            }
            try {
                val connected = future.get()
                if (controller == null) {
                    controller = connected
                    connected.addListener(listener)
                }
                awaitCanonicalDeckBinding(controller!!, 0) { canonical ->
                    if (canonical != null) publishState()
                    onReady(canonical)
                }
            } catch (error: Exception) {
                android.util.Log.e("ResonateMedia3", "Could not connect to Media3 service", error)
                controllerFuture = null
                onReady(null)
            }
        }, mainExecutor)
    }

    /**
     * MediaSession.setPlayer() can complete before an existing MediaController
     * has rebound its Player snapshot. Do not dispatch transport commands until
     * the controller reports the exact physical deck and queue occurrence that
     * the native service currently owns.
     */
    private fun awaitCanonicalDeckBinding(
        connected: MediaController,
        attempt: Int,
        onReady: (MediaController?) -> Unit,
    ) {
        if (released) {
            onReady(null)
            return
        }
        if (controllerMatchesCanonicalDeck(connected)) {
            onReady(connected)
            return
        }
        val service = Media3PlaybackService.instance
        val snapshot = service?.crossfadeState().orEmpty()
        val activeDeckId = snapshot["activeDeckId"] as? String ?: "A"
        val deckKey = if (activeDeckId == "B") "deckB" else "deckA"
        val activeDeck = snapshot[deckKey] as? Map<*, *>
        val expectedMediaId = activeDeck?.get("mediaId") as? String
        val expectedIndex = (activeDeck?.get("mediaItemIndex") as? Number)?.toInt() ?: -1
        val current = connected.currentMediaItem
        if (service == null) {
            onReady(connected)
            return
        }
        if (attempt >= 48) {
            android.util.Log.w(
                "ResonateMedia3",
                "MediaController did not bind to canonical deck $activeDeckId " +
                    "(expected=${expectedMediaId}/${expectedIndex}, " +
                    "observed=${current?.mediaId}/${connected.currentMediaItemIndex})",
            )
            onReady(null)
            return
        }
        mainHandler.postDelayed({
            awaitCanonicalDeckBinding(connected, attempt + 1, onReady)
        }, 50L)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        val generation = ++eventStreamGeneration
        eventSink = events
        if (events != null) {
            ensureConnected { connected ->
                // Connection can finish after this listener has been cancelled or
                // replaced. Never deliver an old subscription's result to a new
                // EventChannel sink.
                if (released || generation != eventStreamGeneration ||
                    eventSink !== events
                ) {
                    return@ensureConnected
                }
                if (connected == null) {
                    events.error("MEDIA3_NOT_READY", "Could not connect to the native Media3 session.", null)
                } else {
                    publishState()
                    schedulePositionUpdates()
                }
            }
        }
    }

    override fun onCancel(arguments: Any?) {
        eventStreamGeneration++
        eventSink = null
        stopPositionUpdates()
    }

    private fun controllerMatchesCanonicalDeck(connected: MediaController): Boolean {
        val service = Media3PlaybackService.instance ?: return true
        val snapshot = service.crossfadeState()
        val activeDeckId = snapshot["activeDeckId"] as? String ?: "A"
        val deckKey = if (activeDeckId == "B") "deckB" else "deckA"
        val activeDeck = snapshot[deckKey] as? Map<*, *>
        val current = connected.currentMediaItem
        return Media3CanonicalDeckBindingPolicy.matches(
            controllerMediaId = current?.mediaId,
            controllerUri = current?.localConfiguration?.uri?.toString(),
            controllerIndex = connected.currentMediaItemIndex,
            controllerPositionMs = connected.currentPosition.coerceAtLeast(0L),
            activeDeckMediaId = activeDeck?.get("mediaId") as? String,
            activeDeckUri = activeDeck?.get("uri") as? String,
            activeDeckIndex = (activeDeck?.get("mediaItemIndex") as? Number)?.toInt() ?: -1,
            activeDeckPositionMs = (activeDeck?.get("positionMs") as? Number)?.toLong() ?: 0L,
        )
    }

    private fun publishState() {
        val player = controller ?: return
        // Do not publish a mixed snapshot (old MediaController player plus new
        // native activeDeckId) during the asynchronous MediaSession rebind.
        if (!controllerMatchesCanonicalDeck(player)) return
        eventSink?.success(stateSnapshot(player))
    }

    private fun stateSnapshot(player: Player): Map<String, Any?> {
        val crossfade = Media3PlaybackService.instance?.crossfadeState()
            ?: mapOf<String, Any?>("status" to "idle", "progress" to 0f,
                "activeVolume" to player.volume, "incomingVolume" to 0f)
        return mapOf(
        "connected" to true,
        "isPlaying" to player.isPlaying,
        "playbackState" to player.playbackState,
        "playWhenReady" to player.playWhenReady,
        "positionMs" to player.currentPosition.coerceAtLeast(0L),
        "bufferedPositionMs" to player.bufferedPosition.coerceAtLeast(0L),
        "isBuffering" to (player.playbackState == Player.STATE_BUFFERING),
        "isCompleted" to (player.playbackState == Player.STATE_ENDED),
        "durationMs" to player.duration.takeIf { it != C.TIME_UNSET }?.coerceAtLeast(0L),
        "mediaId" to player.currentMediaItem?.mediaId,
        "title" to player.mediaMetadata.title?.toString(),
        "artist" to player.mediaMetadata.artist?.toString(),
        "album" to player.mediaMetadata.albumTitle?.toString(),
        "currentMediaItemIndex" to player.currentMediaItemIndex,
        "mediaItemCount" to player.mediaItemCount,
        "repeatMode" to when (player.repeatMode) {
            Player.REPEAT_MODE_ONE -> "one"
            Player.REPEAT_MODE_ALL -> "all"
            else -> "off"
        },
        "shuffleModeEnabled" to player.shuffleModeEnabled,
        "volume" to player.volume,
        "auxiliarySoundPlaying" to (Media3PlaybackService.instance?.isAuxiliarySoundPlaying() == true),
        "voiceCuePlaying" to (Media3PlaybackService.instance?.isVoiceCueSoundPlaying() == true),
        "audioSessionId" to (Media3PlaybackService.instance?.activeAudioSessionId() ?: 0),
        "activeOutputRoute" to Media3PlaybackService.instance?.activeOutputRouteSnapshot(),
        "standbyAudioSessionId" to (Media3PlaybackService.instance?.standbyAudioSessionId() ?: 0),
        "activeDeckId" to (Media3PlaybackService.instance?.activeDeckId() ?: "A"),
        "djDualDeckMode" to (crossfade["djDualDeckMode"] == true),
        "djCrossfaderPosition" to (crossfade["djCrossfaderPosition"] ?: 0.5f),
        "deckA" to crossfade["deckA"],
        "deckB" to crossfade["deckB"],
        "transitionPreview" to crossfade["transitionPreview"],
        "crossfadeStatus" to (crossfade["status"] ?: "idle"),
        "crossfadeProgress" to (crossfade["progress"] ?: 0f),
        "activeDeckVolume" to (crossfade["activeVolume"] ?: player.volume),
        "standbyDeckVolume" to (crossfade["incomingVolume"] ?: 0f),
        "lastMediaTransitionDeckId" to crossfade["lastMediaTransitionDeckId"],
        "lastMediaTransitionMediaId" to crossfade["lastMediaTransitionMediaId"],
        "lastMediaTransitionReason" to crossfade["lastMediaTransitionReason"],
        "lastMediaTransitionReasonName" to crossfade["lastMediaTransitionReasonName"],
        "lastMediaTransitionElapsedRealtimeMs" to crossfade["lastMediaTransitionElapsedRealtimeMs"],
        "lastPreloadInvalidationReason" to crossfade["lastPreloadInvalidationReason"],
        "lastPreloadInvalidationElapsedRealtimeMs" to crossfade["lastPreloadInvalidationElapsedRealtimeMs"],
        "preloadInvalidationCount" to crossfade["preloadInvalidationCount"],
        "incomingMediaId" to crossfade["incomingMediaId"],
        "incomingReady" to (crossfade["incomingReady"] == true),
        "incomingPositionMs" to (crossfade["incomingPositionMs"] ?: 0L),
        "audioDiagnostics" to Media3PlaybackService.instance?.audioDiagnosticsState(),
        "hasError" to (player.playerError != null),
        "error" to player.playerError?.message,
        )
    }

    fun release() {
        released = true
        eventStreamGeneration++
        stopPositionUpdates()
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        controller?.removeListener(listener)
        controller?.release()
        controller = null
        controllerFuture?.cancel(true)
        controllerFuture = null
    }
}
