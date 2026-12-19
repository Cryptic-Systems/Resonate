package com.aetherion.resonate.dsp

import android.content.Context

/** Persists independent measured corrections for each exact opaque output-route identity. */
internal object AcousticCalibrationProfileStore {
    private const val PREFS = "psychic_acoustic_calibration"

    data class Profile(
        val correctionsDb: FloatArray,
        val confidence: Float,
        val measurementCount: Int,
        val routeIdentity: Long,
    )

    private fun prefix(routeIdentity: Long) = "route_$routeIdentity"

    fun save(context: Context, profile: Profile): Boolean {
        if (profile.routeIdentity <= 0L || profile.correctionsDb.size != 8 ||
            profile.correctionsDb.any { !it.isFinite() || it !in -6f..6f } ||
            !profile.confidence.isFinite() || profile.confidence !in 0.5f..1f ||
            profile.measurementCount !in 3..16
        ) return false
        val key = prefix(profile.routeIdentity)
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("${key}_corrections", profile.correctionsDb.joinToString(","))
            .putFloat("${key}_confidence", profile.confidence)
            .putInt("${key}_count", profile.measurementCount)
            .commit()
    }

    fun load(context: Context, currentRouteIdentity: Long): Profile? {
        if (currentRouteIdentity <= 0L) return null
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val key = prefix(currentRouteIdentity)
        val corrections = prefs.getString("${key}_corrections", null)
            ?.split(",")
            ?.mapNotNull { it.toFloatOrNull() }
            ?.toFloatArray() ?: return null
        val profile = Profile(
            corrections,
            prefs.getFloat("${key}_confidence", 0f),
            prefs.getInt("${key}_count", 0),
            currentRouteIdentity,
        )
        return profile.takeIf {
            it.correctionsDb.size == 8 &&
                it.correctionsDb.all { value -> value.isFinite() && value in -6f..6f } &&
                it.confidence.isFinite() && it.confidence in 0.5f..1f &&
                it.measurementCount in 3..16
        }
    }

    fun clear(context: Context, routeIdentity: Long) {
        if (routeIdentity <= 0L) return
        val key = prefix(routeIdentity)
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .remove("${key}_corrections")
            .remove("${key}_confidence")
            .remove("${key}_count")
            .apply()
    }
}
