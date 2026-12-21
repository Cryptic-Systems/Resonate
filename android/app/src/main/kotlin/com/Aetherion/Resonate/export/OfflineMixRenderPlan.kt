package com.Aetherion.Resonate.export

import org.json.JSONObject

/**
 * Strict native-side snapshot of the Dart manifest + sample-frame timeline.
 * This is the only plan shape accepted by the offline renderer bridge.
 */
internal data class OfflineMixRenderPlan(
    val sampleRate: Int,
    val totalFrames: Long,
    val tracks: List<Track>,
    val transitions: List<Transition>,
    /** Canonical enqueue-time DSP settings JSON; parsed only by the offline DSP configurator. */
    val dspSettingsJson: String = "{}",
) {
    data class Track(
        val songId: String,
        val sourceUri: String,
        val durationFrames: Long,
        val outputStartFrame: Long,
        val sourceStartFrame: Long,
        val sourceEndFrame: Long,
    )

    data class SfxCue(
        val assetId: String,
        val assetPath: String,
        val outputFrame: Long,
        val gain: Double,
        val fadeInMs: Int = 0,
        val fadeOutMs: Int = 0,
    )

    data class Transition(
        val outgoingSongId: String,
        val incomingSongId: String,
        val outputStartFrame: Long,
        val durationFrames: Long,
        val outgoingSourceStartFrame: Long,
        val incomingSourceStartFrame: Long,
        val bassDuckAmount: Double? = null,
        val bassDuckDurationFrames: Long? = null,
        val sfxCues: List<SfxCue> = emptyList(),
        val crossfadeCurve: String = "equal_power",
    ) {
        fun toRendererTransition() = OfflineRenderTransition(
            outputStartFrame = outputStartFrame,
            durationFrames = durationFrames,
            outgoingSourceStartFrame = outgoingSourceStartFrame,
            incomingSourceStartFrame = incomingSourceStartFrame,
            bassDuckAmount = bassDuckAmount,
            bassDuckDurationFrames = bassDuckDurationFrames,
            crossfadeCurve = crossfadeCurve,
        )
    }

    fun rendererTransitions(): List<OfflineRenderTransition> =
        transitions.map(Transition::toRendererTransition)

    companion object {
        fun fromJson(raw: String): OfflineMixRenderPlan {
            require(raw.length <= MAX_PLAN_JSON_CHARS) { "Render plan is too large." }
            val root = JSONObject(raw)
            val rate = root.requiredInt("sampleRate")
            require(rate in setOf(32_000, 44_100, 48_000)) { "Unsupported MP3 render sample rate." }
            val totalFrames = root.requiredLong("totalFrames")
            val rawDspSettings = root.opt("dspSettings")
            require(rawDspSettings == null || rawDspSettings is JSONObject) {
                "DSP settings snapshot must be a JSON object."
            }
            val dspSettings = rawDspSettings as? JSONObject ?: JSONObject()
            require(totalFrames > 0L) { "Render duration must be positive." }

            val rawTracks = root.getJSONArray("tracks")
            require(rawTracks.length() in 2..500) { "Render plan must contain 2–500 tracks." }
            val tracks = (0 until rawTracks.length()).map { index ->
                val item = rawTracks.getJSONObject(index)
                val id = item.requiredString("songId")
                val uriText = item.requiredString("sourceUri")
                val uriScheme = uriText.substringBefore(':', "").lowercase()
                require(uriScheme in SUPPORTED_URI_SCHEMES) { "Unsupported source URI scheme for $id." }
                val duration = item.requiredLong("durationFrames")
                val outputStart = item.requiredLong("outputStartFrame")
                val sourceStart = item.requiredLong("sourceStartFrame")
                val sourceEnd = item.requiredLong("sourceEndFrame")
                require(duration > 0L && outputStart >= 0L && sourceStart >= 0L && sourceEnd > sourceStart &&
                    sourceEnd <= duration) { "Invalid source window for $id." }
                Track(id, uriText, duration, outputStart, sourceStart, sourceEnd)
            }
            require(tracks.map { it.songId }.toSet().size == tracks.size) {
                "Render plan track IDs must be unique."
            }
            require(tracks.first().outputStartFrame == 0L) {
                "The first track must begin at the start of the output timeline."
            }

            val rawTransitions = root.getJSONArray("transitions")
            require(rawTransitions.length() == tracks.size - 1) {
                "Render plan requires exactly one transition per adjacent track pair."
            }
            val transitions = (0 until rawTransitions.length()).map { index ->
                val item = rawTransitions.getJSONObject(index)
                val outgoingId = item.requiredString("outgoingSongId")
                val incomingId = item.requiredString("incomingSongId")
                require(outgoingId == tracks[index].songId &&
                    incomingId == tracks[index + 1].songId) {
                    "Transition order does not match the selected track order."
                }
                val outputStart = item.requiredLong("outputStartFrame")
                val duration = item.requiredLong("durationFrames")
                val outgoingStart = item.requiredLong("outgoingSourceStartFrame")
                val incomingStart = item.requiredLong("incomingSourceStartFrame")
                val crossfadeCurve = item.optString("crossfadeCurve", "equal_power")
                require(crossfadeCurve in setOf("linear", "equal_power", "ease_in", "ease_out", "ease_in_out")) {
                    "Unsupported crossfade curve."
                }
                val rawBassDuckAmount = item.opt("bassDuckAmount")
                val rawBassDuckDuration = item.opt("bassDuckDurationFrames")
                val bassDuckAmount: Double?
                val bassDuckDurationFrames: Long?
                if (rawBassDuckAmount == null && rawBassDuckDuration == null) {
                    bassDuckAmount = null
                    bassDuckDurationFrames = null
                } else {
                    require(rawBassDuckAmount is Number && rawBassDuckDuration is Number) {
                        "Incoming bass duck must provide both amount and duration."
                    }
                    val durationNumber = (rawBassDuckDuration as Number).toDouble()
                    require(durationNumber.isFinite() && durationNumber == durationNumber.toLong().toDouble()) {
                        "Incoming bass-duck duration must be an integer frame count."
                    }
                    bassDuckAmount = (rawBassDuckAmount as Number).toDouble()
                    bassDuckDurationFrames = durationNumber.toLong()
                    require(bassDuckAmount.isFinite() && bassDuckAmount > 0.0 && bassDuckAmount <= 1.0 &&
                        bassDuckDurationFrames > 0L && bassDuckDurationFrames <= duration) {
                        "Incoming bass duck is outside the transition window."
                    }
                }
                require(outputStart >= 0L && duration > 0L &&
                    outputStart <= totalFrames && duration <= totalFrames - outputStart) {
                    "Transition exceeds the output timeline."
                }
                val outgoing = tracks[index]
                val incoming = tracks[index + 1]
                require(incomingStart == incoming.sourceStartFrame &&
                    outgoingStart >= outgoing.sourceStartFrame &&
                    outgoingStart <= outgoing.sourceEndFrame &&
                    duration <= outgoing.sourceEndFrame - outgoingStart &&
                    incomingStart >= incoming.sourceStartFrame &&
                    incomingStart <= incoming.sourceEndFrame &&
                    duration <= incoming.sourceEndFrame - incomingStart) {
                    "Transition exceeds a prepared source window."
                }
                val expectedOutputStart = Math.addExact(
                    Math.addExact(outgoing.outputStartFrame, outgoingStart - outgoing.sourceStartFrame),
                    0L,
                )
                require(outputStart == expectedOutputStart) {
                    "Transition output position does not match the outgoing source cue."
                }
                val rawSfxCues = item.opt("sfxCues")
                val sfxCues = mutableListOf<SfxCue>()
                if (rawSfxCues != null) {
                    require(rawSfxCues is org.json.JSONArray) {
                        "SFX cues must be an array."
                    }
                    require(rawSfxCues.length() in 1..MAX_SFX_CUES_PER_TRANSITION) {
                        "Transition exceeds the four-cue SFX limit."
                    }
                    for (cueIndex in 0 until rawSfxCues.length()) {
                        val cue = rawSfxCues.getJSONObject(cueIndex)
                        sfxCues += parseSfxCue(cue, outputStart, duration)
                    }
                } else {
                    // Read the original single-cue shape, but only when its asset
                    // identity/path resolves in the current catalogue. Retired paths
                    // are rejected rather than silently substituted.
                    val rawSfxAssetId = item.opt("sfxAssetId")
                    val rawSfxAssetPath = item.opt("sfxAssetPath")
                    val rawSfxOutputFrame = item.opt("sfxOutputFrame")
                    val rawSfxGain = item.opt("sfxGain")
                    val sfxFields = listOf(rawSfxAssetId, rawSfxAssetPath, rawSfxOutputFrame, rawSfxGain)
                    if (sfxFields.any { it != null }) {
                        require(rawSfxAssetId is String && rawSfxAssetPath is String &&
                            rawSfxOutputFrame is Number && rawSfxGain is Number) {
                            "Legacy SFX cue must provide identity, output frame, and gain together."
                        }
                        val legacyFrame = when (rawSfxOutputFrame) {
                            is Byte, is Short, is Int, is Long -> (rawSfxOutputFrame as Number).toLong()
                            else -> throw IllegalArgumentException("SFX cue output frame must be an integer.")
                        }
                        sfxCues += validateSfxCue(
                            rawSfxAssetId, rawSfxAssetPath, legacyFrame,
                            (rawSfxGain as Number).toDouble(), outputStart, duration,
                        )
                    }
                }
                Transition(
                    outgoingId, incomingId, outputStart, duration, outgoingStart, incomingStart,
                    bassDuckAmount, bassDuckDurationFrames,
                    sfxCues.toList(), crossfadeCurve,
                )
            }

            // The timeline is contiguous in output time; source gaps are permitted only
            // where the manifest explicitly places the next transition cue.
            for (index in transitions.indices) {
                if (index > 0) {
                    val previousEnd = Math.addExact(
                        transitions[index - 1].outputStartFrame,
                        transitions[index - 1].durationFrames,
                    )
                    require(transitions[index].outputStartFrame >= previousEnd) {
                        "Transition windows overlap or are out of order."
                    }
                }
            }
            for (index in transitions.indices) {
                require(tracks[index + 1].outputStartFrame == transitions[index].outputStartFrame) {
                    "Incoming track placement does not align with its transition."
                }
            }
            val last = tracks.last()
            val expectedTotalFrames = Math.addExact(
                last.outputStartFrame,
                last.sourceEndFrame - last.sourceStartFrame,
            )
            require(totalFrames == expectedTotalFrames) {
                "Total output frames do not match the final track placement."
            }
            val finalTransitionEnd = Math.addExact(
                transitions.last().outputStartFrame,
                transitions.last().durationFrames,
            )
            require(totalFrames >= finalTransitionEnd) {
                "Final track window exceeds output duration."
            }

            require(transitions.sumOf { it.sfxCues.size } <= MAX_SFX_CUES_PER_PLAN) {
                "Render plan exceeds the total SFX cue limit."
            }
            return OfflineMixRenderPlan(rate, totalFrames, tracks, transitions, dspSettings.toString())
        }

        private const val MAX_PLAN_JSON_CHARS = 2 * 1024 * 1024
        private const val MAX_SFX_CUES_PER_TRANSITION = 4
        private const val MAX_SFX_CUES_PER_PLAN = 32
        private val SUPPORTED_URI_SCHEMES = setOf("content", "file", "android.resource")
        private val APPROVED_SFX_ASSETS = OfflineMixSfxCatalog.APPROVED_ASSETS


        private fun parseSfxCue(
            cue: JSONObject,
            outputStart: Long,
            duration: Long,
        ): SfxCue {
            val assetId = cue.requiredString("assetId")
            val assetPath = cue.requiredString("assetPath")
            val rawFrame = cue.opt("outputFrame")
            val outputFrame = when (rawFrame) {
                is Byte, is Short, is Int, is Long -> (rawFrame as Number).toLong()
                else -> throw IllegalArgumentException("SFX cue output frame must be an integer.")
            }
            val rawGain = cue.opt("gain")
            require(rawGain is Number) { "SFX cue gain must be numeric." }
            val fadeInMs = optionalNonNegativeInt(cue.opt("fadeInMs"), "fadeInMs")
            val fadeOutMs = optionalNonNegativeInt(cue.opt("fadeOutMs"), "fadeOutMs")
            return validateSfxCue(
                assetId, assetPath, outputFrame, rawGain.toDouble(), outputStart, duration,
                fadeInMs, fadeOutMs,
            )
        }

        private fun validateSfxCue(
            assetId: String,
            assetPath: String,
            outputFrame: Long,
            gain: Double,
            outputStart: Long,
            duration: Long,
            fadeInMs: Int = 0,
            fadeOutMs: Int = 0,
        ): SfxCue {
            val approvedAsset = APPROVED_SFX_ASSETS[assetId]
                ?: throw IllegalArgumentException("SFX cue references an unapproved bundled asset.")
            require(approvedAsset.path == assetPath) {
                "SFX cue references an unapproved bundled asset."
            }
            require(gain.isFinite() && gain > 0.0 && gain <= 0.12 &&
                outputFrame >= outputStart &&
                outputFrame < Math.addExact(outputStart, duration) &&
                fadeInMs >= 0 && fadeOutMs >= 0 &&
                fadeInMs.toLong() + fadeOutMs.toLong() <= approvedAsset.durationMs.toLong()) {
                "SFX cue timing, gain, or fade envelope is outside the approved bounds."
            }
            return SfxCue(assetId, assetPath, outputFrame, gain, fadeInMs, fadeOutMs)
        }

        private fun optionalNonNegativeInt(raw: Any?, key: String): Int {
            if (raw == null) return 0
            require(raw is Number) { "SFX cue $key must be an integer." }
            val number = (raw as Number).toDouble()
            require(number.isFinite() && number >= 0.0 &&
                number == number.toLong().toDouble() && number <= Int.MAX_VALUE.toDouble()) {
                "SFX cue $key must be a non-negative integer."
            }
            return number.toInt()
        }

        private fun JSONObject.requiredString(key: String): String {
            val value = opt(key)
            require(value is String && value.isNotBlank()) { "Missing or invalid $key." }
            return value
        }

        private fun JSONObject.requiredLong(key: String): Long {
            val value = opt(key)
            require(value is Number) { "Missing or invalid $key." }
            val number = value as Number
            return when (number) {
                is Byte, is Short, is Int, is Long -> number.toLong().also {
                    require(it >= 0L) { "Invalid integer $key." }
                }
                else -> throw IllegalArgumentException("Invalid integer $key.")
            }
        }

        private fun JSONObject.requiredInt(key: String): Int {
            val value = requiredLong(key)
            require(value <= Int.MAX_VALUE) { "Invalid integer $key." }
            return value.toInt()
        }
    }
}
