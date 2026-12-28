package com.Aetherion.Resonate.media

/**
 * Pure decision model for Resonate's Android audio-focus response.
 *
 * Time inputs are Android SystemClock.elapsedRealtime() values, never wall
 * clock timestamps. The service remains responsible for applying pause, play,
 * and gain changes to the canonical Media3 deck.
 */
internal class Media3AudioFocusPolicy(
    automationEnabled: Boolean = true,
    level: Int = 2,
) {
    enum class Loss {
        DUCK,
        TRANSIENT,
        PERMANENT,
    }

    data class Decision(
        val pausePlayback: Boolean = false,
        val resumePlayback: Boolean = false,
        val duckGain: Float? = null,
        val restoreGain: Boolean = false,
    )

    var automationEnabled: Boolean = automationEnabled
        private set
    var level: Int = level.coerceIn(1, 4)
        private set

    private var focusLossAtMs: Long? = null
    private var resumePending = false
    private var duckPending = false

    fun updateSettings(automationEnabled: Boolean, level: Int) {
        this.automationEnabled = automationEnabled
        this.level = level.coerceIn(1, 4)
        if (!automationEnabled || this.level < 3) {
            resumePending = false
        }
    }

    fun onFocusLoss(loss: Loss, wasPlaying: Boolean, elapsedRealtimeMs: Long): Decision {
        if (elapsedRealtimeMs < 0L) return Decision(pausePlayback = true)
        return when (loss) {
            Loss.DUCK -> {
                // A newer duck event supersedes any older full-loss timer.
                focusLossAtMs = null
                resumePending = false
                if (!automationEnabled) {
                    duckPending = false
                    resumePending = false
                    Decision(pausePlayback = wasPlaying)
                } else {
                    duckPending = true
                    Decision(duckGain = if (level == 1) 0.18f else 0.32f)
                }
            }
            Loss.TRANSIENT -> {
                duckPending = false
                focusLossAtMs = elapsedRealtimeMs
                resumePending = wasPlaying && automationEnabled && level >= 3
                Decision(pausePlayback = wasPlaying, restoreGain = true)
            }
            Loss.PERMANENT -> {
                focusLossAtMs = null
                resumePending = false
                duckPending = false
                Decision(pausePlayback = wasPlaying, restoreGain = true)
            }
        }
    }

    fun onFocusGain(elapsedRealtimeMs: Long, communicationActive: Boolean): Decision {
        if (duckPending) {
            duckPending = false
            focusLossAtMs = null
            resumePending = false
            return Decision(restoreGain = true)
        }
        val lostAt = focusLossAtMs ?: return Decision()
        val elapsed = elapsedRealtimeMs - lostAt
        val windowMs = when {
            !automationEnabled -> 0L
            level == 3 -> 30_000L
            level == 4 -> 180_000L
            else -> 0L
        }
        val shouldResume = resumePending &&
            !communicationActive &&
            elapsed >= 0L &&
            elapsed <= windowMs
        focusLossAtMs = null
        resumePending = false
        return Decision(resumePlayback = shouldResume)
    }

    /** A manual transport command always cancels a pending automatic resume. */
    fun onUserTransportIntent() {
        focusLossAtMs = null
        resumePending = false
        duckPending = false
    }
}
