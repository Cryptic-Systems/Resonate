package com.Aetherion.Resonate.dsp

import android.content.Context

/** Persists measured corrections only under the exact opaque output-route identity. */
internal object AcousticCalibrationProfileStore {
    private const val PREFS = "psychic_acoustic_calibration"
    private const val KEY_ROUTE = "route_identity"
    private const val KEY_CORRECTIONS = "corrections_db"
    private const val KEY_CONFIDENCE = "confidence"
    private const val KEY_COUNT = "measurement_count"

    data class Profile(
        val correctionsDb: FloatArray,
        val confidence: Float,
        val measurementCount: Int,
        val routeIdentity: Long,
    )

    fun save(context: Context, profile: Profile): Boolean {
        if (profile.routeIdentity <= 0L || profile.correctionsDb.size != 8 ||
            profile.correctionsDb.any { !it.isFinite() || it !in -6f..6f } ||
            !profile.confidence.isFinite() || profile.confidence !in 0.5f..1f ||
            profile.measurementCount !in 3..16
        ) return false
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putLong(KEY_ROUTE, profile.routeIdentity)
            .putString(KEY_CORRECTIONS, profile.correctionsDb.joinToString(","))
            .putFloat(KEY_CONFIDENCE, profile.confidence)
            .putInt(KEY_COUNT, profile.measurementCount)
            .commit()
    }

    fun load(context: Context, currentRouteIdentity: Long): Profile? {
        if (currentRouteIdentity <= 0L) return null
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val route = prefs.getLong(KEY_ROUTE, 0L)
        if (route != currentRouteIdentity) return null
        val corrections = prefs.getString(KEY_CORRECTIONS, null)
            ?.split(",")
            ?.mapNotNull { it.toFloatOrNull() }
            ?.toFloatArray() ?: return null
        val profile = Profile(
            corrections,
            prefs.getFloat(KEY_CONFIDENCE, 0f),
            prefs.getInt(KEY_COUNT, 0),
            route,
        )
        return profile.takeIf {
            it.correctionsDb.size == 8 &&
                it.correctionsDb.all { value -> value.isFinite() && value in -6f..6f } &&
                it.confidence.isFinite() && it.confidence in 0.5f..1f &&
                it.measurementCount in 3..16
        }
    }

    fun clear(context: Context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().apply()
    }
}
