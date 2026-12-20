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

    /**
     * breakdownDrop has its own staged execution. Other strategy families use
     * the user's selected crossfade curve as the explicitly disclosed safe
     * reference blend until their dedicated DSP is implemented.
     */
    fun gains(
        strategy: String,
        progress: Double,
        mode: String = "transition",
        crossfadeCurve: String = "equal_power",
    ): Gains {
        require(mode in setOf("transition", "outgoing", "incoming"))
        if (mode == "outgoing") return Gains(outgoing = 1.0, incoming = 0.0)
        if (mode == "incoming") return Gains(outgoing = 0.0, incoming = 1.0)
        val p = if (progress.isFinite()) progress.coerceIn(0.0, 1.0) else 0.0
        if (strategy == "breakdownDrop") {
            // Let the outgoing section establish the breakdown, then introduce
            // the incoming deck over the final 45% of the audition window.
            if (p <= 0.55) return Gains(outgoing = 1.0, incoming = 0.0)
            val local = ((p - 0.55) / 0.45).coerceIn(0.0, 1.0)
            val (outgoing, incoming) = Media3CrossfadeEnvelope.gains(
                local.toFloat(),
                "equal_power",
            )
            return Gains(outgoing.toDouble(), incoming.toDouble())
        }
        val (outgoing, incoming) = Media3CrossfadeEnvelope.gains(
            p.toFloat(),
            crossfadeCurve.takeIf { it in Media3CrossfadeEnvelope.supportedCurves } ?: "equal_power",
        )
        return Gains(outgoing.toDouble(), incoming.toDouble())
    }
}
