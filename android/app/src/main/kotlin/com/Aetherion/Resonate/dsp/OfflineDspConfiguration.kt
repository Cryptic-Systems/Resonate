package com.Aetherion.Resonate.dsp

import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.pow

/** Deterministic, route-independent subset of the enqueue-time DSP snapshot. */
internal data class OfflineDspConfiguration(
    val processingEnabled: Boolean,
    val eqEnabled: Boolean,
    val frequenciesHz: FloatArray,
    val gainsDb: FloatArray,
    val qs: FloatArray,
    val types: IntArray,
    val preampLinear: Double,
    val limiterEnabled: Boolean,
    val limiterMode: Int,
    val limiterThresholdDb: Float,
    val limiterReleaseMs: Float,
    val limiterAttackMs: Float,
    val limiterLookaheadMs: Float,
    val limiterKneeDb: Float,
    val limiterHighCeilingDb: Float,
    val limiterLowCeilingDb: Float,
    val crossoverHz: Float,
    val ditherEnabled: Boolean,
    val ditherMode: Int,
) {
    companion object {
        private val graphicFrequencies = floatArrayOf(
            20f, 25f, 32f, 40f, 50f, 63f, 80f, 100f, 125f, 160f,
            200f, 250f, 315f, 400f, 500f, 630f, 800f, 1000f, 1250f, 1600f,
            2000f, 2500f, 3150f, 4000f, 5000f, 6300f, 8000f, 10000f, 12500f, 16000f, 20000f,
        )

        fun fromJson(raw: String): OfflineDspConfiguration {
            val json = JSONObject(raw)
            fun number(key: String, default: Double, min: Double, max: Double): Double {
                val value = json.opt(key) ?: return default
                require(value is Number && value.toDouble().isFinite()) { "Invalid offline DSP setting: $key." }
                return value.toDouble().also { require(it in min..max) { "Offline DSP setting out of range: $key." } }
            }
            fun boolean(key: String, default: Boolean): Boolean {
                val value = json.opt(key) ?: return default
                require(value is Boolean) { "Invalid offline DSP setting: $key." }
                return value
            }
            fun integer(key: String, default: Int, min: Int, max: Int): Int {
                val value = json.opt(key) ?: return default
                require(value is Int && value in min..max) { "Invalid offline DSP setting: $key." }
                return value
            }

            val parametric = json.optJSONArray("parametricEqBands")
            val frequencies: FloatArray
            val gains: FloatArray
            val qs: FloatArray
            val types: IntArray
            if (parametric != null && parametric.length() > 0) {
                require(parametric.length() <= 31) { "Offline EQ has too many bands." }
                val parsed = (0 until parametric.length()).map { index ->
                    val band = parametric.optJSONObject(index)
                        ?: throw IllegalArgumentException("Invalid offline parametric EQ band.")
                    fun bandNumber(key: String, default: Double, min: Double, max: Double): Double {
                        val value = band.opt(key) ?: return default
                        require(value is Number && value.toDouble().isFinite()) { "Invalid parametric EQ $key." }
                        return value.toDouble().also { require(it in min..max) { "Parametric EQ $key is out of range." } }
                    }
                    val rawType = band.opt("type") ?: 0
                    require(rawType is Int && rawType in 0..4) { "Invalid parametric EQ filter type." }
                    Triple(
                        floatArrayOf(
                            bandNumber("frequencyHz", 1000.0, 20.0, 20000.0).toFloat(),
                            bandNumber("gainDb", 0.0, -24.0, 24.0).toFloat(),
                            bandNumber("q", 4.3, 0.1, 18.0).toFloat(),
                        ),
                        rawType as Int,
                        index,
                    )
                }
                frequencies = FloatArray(parsed.size) { parsed[it].first[0] }
                gains = FloatArray(parsed.size) { parsed[it].first[1] }
                qs = FloatArray(parsed.size) { parsed[it].first[2] }
                types = IntArray(parsed.size) { parsed[it].second }
            } else {
                val graphic = json.optJSONArray("eqBandGainsDb") ?: JSONArray()
                require(graphic.length() <= graphicFrequencies.size) { "Offline graphic EQ has too many bands." }
                frequencies = FloatArray(graphic.length()) { graphicFrequencies[it] }
                gains = FloatArray(graphic.length()) { index ->
                    val value = graphic.opt(index)
                    require(value is Number && value.toDouble().isFinite()) { "Invalid graphic EQ gain." }
                    value.toDouble().also { require(it in -12.0..12.0) }.toFloat()
                }
                qs = FloatArray(graphic.length()) { 4.3f }
                types = IntArray(graphic.length())
            }

            val preampDb = number("preampDb", 0.0, -6.0, 6.0)
            return OfflineDspConfiguration(
                processingEnabled = boolean("masterEnabled", true),
                eqEnabled = boolean("eqEnabled", true),
                frequenciesHz = frequencies,
                gainsDb = gains,
                qs = qs,
                types = types,
                preampLinear = 10.0.pow(preampDb / 20.0),
                limiterEnabled = boolean("limiterEnabled", true),
                limiterMode = integer("limiterMode", 0, 0, 3),
                limiterThresholdDb = number("limiterThresholdDb", -1.0, -24.0, 0.0).toFloat(),
                limiterReleaseMs = number("limiterReleaseMs", 50.0, 1.0, 2000.0).toFloat(),
                limiterAttackMs = number("limiterAttackMs", 0.1, 0.01, 100.0).toFloat(),
                limiterLookaheadMs = number("limiterLookaheadMs", 2.0, 0.0, 40.0).toFloat(),
                limiterKneeDb = number("limiterKneeDb", 0.0, 0.0, 12.0).toFloat(),
                limiterHighCeilingDb = number("limiterHighCeilingDb", -0.5, -12.0, -0.05).toFloat(),
                limiterLowCeilingDb = number("limiterLowCeilingDb", -0.2, -12.0, -0.05).toFloat(),
                crossoverHz = number("crossoverHz", 120.0, 80.0, 200.0).toFloat(),
                ditherEnabled = boolean("ditherEnabled", false),
                ditherMode = integer("ditherMode", 1, 0, 2),
            )
        }
    }
}
