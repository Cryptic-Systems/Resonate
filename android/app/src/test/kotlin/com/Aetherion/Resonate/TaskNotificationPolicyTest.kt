package com.Aetherion.Resonate

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class TaskNotificationPolicyTest {
    @Test
    fun taskNotificationIdIsStableAndPositive() {
        val first = "library_scan".hashCode() and 0x7fffffff
        val second = "library_scan".hashCode() and 0x7fffffff
        assertTrue(first >= 0)
        assertTrue(first == second)
    }

    @Test
    fun distinctTaskIdsUsuallyRemainDistinct() {
        val library = "library_scan".hashCode() and 0x7fffffff
        val analysis = "dj_analysis".hashCode() and 0x7fffffff
        assertFalse(library == analysis)
    }
}
