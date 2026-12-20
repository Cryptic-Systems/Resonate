package com.Aetherion.Resonate.media

/** Pure gain envelope for isolated two-deck Transition Studio auditions. */
internal object Media3TransitionPreviewEnvelope {
    data class Gains(val outgoing: Double, val incoming: Double)

    fun requiredDecksReady(mode: String, outgoingReady: Boolean, incomingReady: Boolean): Boolean =
        when (mode) {
            "outgoing" -> outgoingReady
            "incoming" -> incomingReady
            "transition" -> outgoingReady && incomingReady
            else -> false
        }


    /** Only breakdownDrop has a dedicated execution today; all others fall back safely. */
    fun gains(strategy: String, progress: Double, mode: String = "transition"): Gains {
        require(mode in setOf("transition", "outgoing", "incoming"))
        if (mode == "outgoing") return Gains(outgoing = 1.0, incoming = 0.0)
        if (mode == "incoming") return Gains(outgoing = 0.0, incoming = 1.0)
        val p = if (progress.isFinite()) progress.coerceIn(0.0, 1.0) else 0.0
        if (strategy == "breakdownDrop") {
            // Let the outgoing section establish the breakdown, then introduce
            // the incoming deck over the final 45% of the audition window.
            if (p <= 0.55) return Gains(outgoing = 1.0, incoming = 0.0)
            val local = ((p - 0.55) / 0.45).coerceIn(0.0, 1.0)
            val angle = local * Math.PI / 2.0
            return Gains(outgoing = kotlin.math.cos(angle), incoming = kotlin.math.sin(angle))
        }
        // Explicit safe reference fallback until the other techniques have
        // their own DSP/time-alignment implementations.
        val angle = p * Math.PI / 2.0
        return Gains(outgoing = kotlin.math.cos(angle), incoming = kotlin.math.sin(angle))
    }
}
